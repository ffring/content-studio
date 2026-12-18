import SwiftUI
import AppKit

@MainActor func checkTrends() throws {
    func check(_ value:Bool,_ message:String,line:Int = #line) throws {
        if !value {throw Problem("TrendChecks "+String(line)+" — "+message)}
    }
    func json(_ url:URL) throws -> Row {
        try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row ?? [:]
    }
    let root=fm.temporaryDirectory.appendingPathComponent("TrendChecks-"+UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:true)
    let keep=ProcessInfo.processInfo.environment["TREND_PNG_DIR"]
    defer {try? fm.removeItem(at:root)}
    let m=Studio(root,test:true)
    let project=try m.db.register("Moonia",folder:nil)
    m.refresh()
    let db=m.db
    let folder=db.trendFolder(project),feedFile=db.trendFeedFile(project),marks=db.trendDecisionFile(project)

    // Numbers and dates
    try check(TrendFormat.compact(1_234_567)=="1,2 млн","1,2 млн")
    try check(TrendFormat.compact(846_123)=="846 тыс.","846 тыс.")
    try check(TrendFormat.compact(5_400)=="5,4 тыс." && TrendFormat.compact(999)=="999" && TrendFormat.compact(12_000_000)=="12 млн","границы")
    try check(TrendFormat.ratio(12.4)=="×12" && TrendFormat.ratio(3.46)=="×3,5","норма")
    let now=TrendFormat.day("2026-12-18") ?? Date()
    try check(TrendFormat.age("2026-12-15",now:now)=="3 дня назад" && TrendFormat.age("2026-12-17",now:now)=="вчера" && TrendFormat.age("2026-11-01",now:now)=="месяц назад","возраст")
    try check(TrendFormat.date("2026-12-18T14:20:00Z") != nil && TrendFormat.date("2026-12-18T14:20:00+03:00") != nil,"даты")

    // Project without a feed
    var feed=try db.trendFeed(project)
    try check(!feed.exists && feed.items.isEmpty,"Нет ленты — нет трендов, без ошибки")
    try check(try db.trendDecisions(project).isEmpty,"Нет отметок")

    // Feed with missing optional fields, unknown fields and a junk row
    try fm.createDirectory(at:folder.appendingPathComponent("thumbs"),withIntermediateDirectories:true)
    func rows(_ ids:[String])->[Row] {
        ids.enumerated().map{i,id in
            ["id":id,"platform":i%2==0 ? "YouTube":"TikTok","url":"https://example.com/v/"+id,"author":"@автор"+id,"title":"Title "+id,"titleRu":"Ролик "+id,
             "type":i%3==0 ? "Интерактив":i%3==1 ? "История":"Другое","views":1_200_000/(i+1),"likes":NSNull(),"ratio":12.0-Double(i),
             "publishedAt":"2026-12-1"+String(i+1),"foundAt":"2026-12-18","seconds":24+i,"summary":"Что в ролике "+id,"why":"Почему залетел "+id,
             "ideaTitle":"Идея "+id,"idea":"Сделать для Moonia по мотивам "+id,"thumb":"thumbs/"+id+".png","clip":NSNull(),"mystery":["x":1]]
        }
    }
    func write(_ items:[Any],updated:String="2026-12-18T14:20:00+03:00") throws {
        let data=try JSONSerialization.data(withJSONObject:["updatedAt":updated,"items":items])
        try data.write(to:feedFile,options:.atomic)
    }
    let ids=["a1","b2","c3","d4"]
    var items:[Any]=rows(ids)
    items.append(["id":"bare"] as Row)
    items.append(["nope":1] as Row)
    items.append("junk")
    try write(items)
    feed=try db.trendFeed(project)
    try check(feed.exists && feed.items.count==5 && feed.updated != nil,"Лента читается, мусорные строки пропущены")
    let bare=feed.items.first{$0.id=="bare"}
    try check(bare != nil && bare?.ratio==nil && bare?.views==0 && bare?.headline=="","Минимальная запись не ломает ленту")
    guard let first=feed.items.first else {throw Problem("Пустая лента")}
    try check(first.ratio==12 && first.seconds==24 && first.likes==nil,"Поля прочитаны")
    try check(db.trendAsset(project,"../x.png")==nil && db.trendAsset(project,"/etc/passwd")==nil && db.trendAsset(project,"thumbs/a1.png") != nil,"Пути внутри папки трендов")

    // Work → one card on top of the plan column
    _=try m.db.save(project,id:nil,fields:["title":"Старая идея","status":"plan"])
    let other=try db.load(project).first?.order ?? 0
    var result=try db.decideTrend(project,first,.work)
    let cardID=first.cardID
    try check(cardID=="t-a1","Постоянный идентификатор")
    guard let card=result.cards.first(where:{$0.id==cardID}) else {throw Problem("Карточка не создана")}
    try check(card.stage == .plan && card.files.isEmpty && card.order<other,"Сверху колонки «В планах»")
    try check(card.title=="Идея a1" && card.info=="Сделать для Moonia по мотивам a1" && card.pipeline=="Интерактив" && card.category=="","Поля карточки")
    try check(card.notes.contains("Референс: https://example.com/v/a1") && card.notes.contains("Что в ролике: Что в ролике a1") && card.notes.contains("Почему залетел: Почему залетел a1"),"Заметки")
    try check(card.raw.str("trend")=="a1" && card.raw.str("reference")=="https://example.com/v/a1" && card.link.isEmpty,"Референс отдельно от публикации")
    try check(try db.trendDecisions(project)["a1"]?.status == .work,"Отметка сохранена")
    let state=db.stateURL(project)
    func plans()throws->Index {try json(state)["plans"] as? Index ?? [:]}
    try check(try plans().keys.filter{$0.hasPrefix("t-")}.count==1,"Одна карточка")

    // Repeat: no duplicate
    result=try db.decideTrend(project,first,.work)
    try check(result.cards.filter{$0.id==cardID}.count==1 && (try plans().keys.filter{$0.hasPrefix("t-")}.count==1),"Повторное нажатие не создаёт дубль")

    // Return: an untouched plan card goes away, the mark is cleared
    result=try db.decideTrend(project,first,nil)
    try check(result.note==nil && result.cards.first(where:{$0.id==cardID})?.removed==true,"Вернули — карточка убрана")
    try check(try db.trendDecisions(project)["a1"]==nil,"Отметка снята")
    // Work again restores the removed card, no new key
    result=try db.decideTrend(project,first,.work)
    try check(result.cards.first(where:{$0.id==cardID})?.removed==false && (try plans().keys.filter{$0.hasPrefix("t-")}.count==1),"Убранная карточка восстановлена")

    // Return when the card has moved on: left alone, with a message
    let second=feed.items[1]
    _=try db.decideTrend(project,second,.work)
    _=try db.move(project,id:second.cardID,stage:.ready,before:nil)
    result=try db.decideTrend(project,second,nil)
    try check(result.note != nil && result.cards.first(where:{$0.id==second.cardID})?.removed==false,"Карточка в работе остаётся на доске")
    try check(try db.trendDecisions(project)[second.id]==nil,"Отметка всё равно снята")

    // Skip creates nothing
    let third=feed.items[2]
    result=try db.decideTrend(project,third,.skip)
    try check(!result.cards.contains{$0.id==third.cardID} && (try db.trendDecisions(project))[third.id]?.status == .skip,"Мимо — без карточки")
    let marksText=try String(contentsOf:marks,encoding:.utf8)
    try check(marksText.contains("\"skip\"") && marksText.contains("\"at\""),"Формат отметок")

    // The video vanished from the feed: the mark and the card stay
    try write(rows(["b2"]))
    feed=try db.trendFeed(project)
    try check(feed.items.count==1 && (try db.trendDecisions(project))["a1"]?.status == .work,"Отметки живут отдельно от ленты")
    try check(try db.load(project).contains{$0.id==cardID && !$0.removed},"Карточка не пропала вместе с роликом")
    try write(rows(ids))
    feed=try db.trendFeed(project)

    // Old data: board without any trend fields
    try check(try db.load(project).contains{$0.title=="Старая идея" && $0.raw["reference"]==nil},"Старые карточки читаются")

    // Broken feed: a clear message, decisions and board still work
    try Data("{oops".utf8).write(to:feedFile)
    do {_=try db.trendFeed(project);throw NSError(domain:"Битую ленту нельзя читать молча",code:1)} catch let e as Problem {
        try check((e.errorDescription ?? "").contains("feed.json"),"Понятное сообщение")
    }
    try check(try db.load(project).count>=3 && (try db.trendDecisions(project)).count==2,"Остальное работает при битой ленте")
    try Data("{\"items\":\"no\"}".utf8).write(to:feedFile)
    do {_=try db.trendFeed(project);throw NSError(domain:"Лента без списка",code:1)} catch is Problem {}
    // Broken marks file stays untouched
    try Data("[bad".utf8).write(to:marks)
    do {_=try db.decideTrend(project,feed.items[3],.skip);throw NSError(domain:"Битые отметки",code:1)} catch is Problem {}
    try check(try String(contentsOf:marks,encoding:.utf8)=="[bad","Битые отметки не затёрты")
    try fm.removeItem(at:marks)
    try write(rows(ids))
    feed=try db.trendFeed(project)

    // Page model: tabs, filters, sorting, search
    let board=TrendBoard()
    board.load(m)
    try check(board.problem==nil && board.feed.items.count==4,"Модель страницы")
    try check(board.count(.new)==4 && board.count(.work)==0,"Счётчики")
    _=board.decide(m,feed.items[0],.work)
    _=board.decide(m,feed.items[1],.skip)
    try check(board.count(.new)==2 && board.count(.work)==1 && board.count(.skip)==1,"Счётчики после решений")
    try check(board.list(query:"").map(\.id)==["c3","d4"],"Сортировка по норме")
    board.sort = .fresh
    try check(board.list(query:"").first?.id=="d4","Свежие")
    board.sort = .norm
    try check(board.list(query:"по мотивам c3").map(\.id)==["c3"],"Поиск по идее")
    board.type="История"
    try check(board.list(query:"",tab:.skip).map(\.id)==["b2"],"Фильтр типа")
    board.type="";board.platform="TikTok"
    try check(board.list(query:"",tab:.skip).map(\.id)==["b2"] && board.list(query:"",tab:.skip).filter{$0.platform=="YouTube"}.isEmpty,"Фильтр площадки")
    board.platform=""
    try check(m.items.contains{$0.id=="t-a1"},"Доска получила карточку")
    _=board.decide(m,feed.items[0],nil)
    try check(board.count(.work)==0 && m.items.first{$0.id=="t-a1"}?.removed==true,"Вернуть")

    if let keep {try renderTrends(m,board,feed,into:URL(fileURLWithPath:keep),folder:folder)}
    // A look at a real feed: TREND_REAL_DIR is a project's trends folder; it is copied, never written to.
    if let keep,let real=ProcessInfo.processInfo.environment["TREND_REAL_DIR"] {
        try? fm.removeItem(at:folder)
        try fm.copyItem(at:URL(fileURLWithPath:real),to:folder)
        try? fm.removeItem(at:marks)
        board.load(m)
        let live=try db.trendFeed(project)
        try renderTrends(m,board,live,into:URL(fileURLWithPath:keep),folder:folder,prefix:"real-",fake:false)
    }
}

/// Pictures of the page and of the panel for a visual check: only when TREND_PNG_DIR is set.
@MainActor func renderTrends(_ m:Studio,_ board:TrendBoard,_ feed:TrendFeed,into out:URL,folder:URL,prefix:String="",fake:Bool=true) throws {
    try fm.createDirectory(at:out,withIntermediateDirectories:true)
    try fm.createDirectory(at:folder.appendingPathComponent("thumbs"),withIntermediateDirectories:true)
    let palette:[NSColor]=[.systemPurple,.systemOrange,.systemTeal,.systemPink,.systemIndigo,.systemGreen]
    for (i,t) in feed.items.enumerated() where fake {
        let size=NSSize(width:360,height:640)
        let image=NSImage(size:size,flipped:false){rect in
            palette[i%palette.count].setFill();rect.fill()
            NSColor.black.withAlphaComponent(0.25).setFill();NSRect(x:0,y:0,width:360,height:260).fill()
            return true
        }
        guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) else {continue}
        try png.write(to:folder.appendingPathComponent(t.thumb))
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    func spin(_ s:Double){RunLoop.current.run(until:Date().addingTimeInterval(s))}
    func snapshot<V:View>(_ view:V,_ width:CGFloat,_ height:CGFloat,_ name:String) throws {
        let host=NSHostingView(rootView:view.environmentObject(m).environment(\.colorScheme,.light))
        let win=NSWindow(contentRect:NSRect(x:-20000,y:-20000,width:width,height:height),styleMask:.borderless,backing:.buffered,defer:false)
        win.alphaValue=0;win.ignoresMouseEvents=true;win.animationBehavior = .none
        win.contentView=host
        host.frame=NSRect(x:0,y:0,width:width,height:height)
        for _ in 0..<12 {host.layoutSubtreeIfNeeded();spin(0.15)}
        guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw Problem("Нет картинки "+name)}
        host.cacheDisplay(in:host.bounds,to:rep)
        guard let png=rep.representation(using:.png,properties:[:]) else {throw Problem("Нет PNG "+name)}
        try png.write(to:out.appendingPathComponent(name+".png"))
    }
    m.refresh()
    m.page = .trends
    board.type="";board.platform="";board.tab = .new;board.sort = .norm
    for width in [1010,1330] as [CGFloat] {
        try snapshot(Home(),width,760,prefix+"page-\(Int(width))")
    }
    try snapshot(TrendDetail(board:board,start:feed.items[0].id,close:{}),1010,760,prefix+"panel-1010")
    if !fake,let story=feed.items.first(where:{$0.type=="История"}) {
        board.type="История"
        try snapshot(Home(),1330,760,prefix+"stories-1330")
        try snapshot(TrendDetail(board:board,start:story.id,close:{}),1010,760,prefix+"story-panel")
        board.type=""
    }
}

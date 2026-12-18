import SwiftUI
import AppKit
import AVKit
import ImageIO

private let ink=Color(0x1c1d27), muted=Color(0x707485), line=Color(0xe6e6ed), paper=Color(0xf6f6f9)

// MARK: - Data. The feed is written by a separate collector; the app only reads it.

enum TrendStatus:String,CaseIterable {
    case new,work,skip
    var title:String {switch self {case .new:"Новые";case .work:"В работе";case .skip:"Мимо"}}
}
struct TrendDecision {
    var status:TrendStatus
    var at:String
}
struct Trend:Identifiable {
    let id:String
    let platform,url,author,title,titleRu,type,summary,why,ideaTitle,idea,thumb,clip,lang:String
    let publishedAt,foundAt:String
    let views:Int
    let likes,comments,norm,seconds:Int?
    let ratio:Double?
    var headline:String {titleRu.isEmpty ? title:titleRu}
    var pipeline:String {type=="Интерактив" ? "Интерактив":type=="История" ? "История из жизни":"Ролик"}
    var cardID:String {Library.trendCard(id)}
    var search:String {[headline,title,author,summary,why,ideaTitle,idea,platform].joined(separator:" ")}
    init?(_ r:Row) {
        guard let id=r["id"] as? String,!id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        self.id=id
        platform=r.str("platform");url=r.str("url");author=r.str("author");title=r.str("title");titleRu=r.str("titleRu")
        let kind=r.str("type");type=["Интерактив","История"].contains(kind) ? kind:"Другое"
        summary=r.str("summary");why=r.str("why");ideaTitle=r.str("ideaTitle");idea=r.str("idea")
        thumb=r.str("thumb");clip=r.str("clip");lang=r.str("lang")
        publishedAt=r.str("publishedAt");foundAt=r.str("foundAt")
        views=max(0,r.int("views") ?? 0)
        likes=r.int("likes");comments=r.int("comments");norm=r.int("norm");seconds=r.int("seconds").flatMap{$0>0 ? $0:nil}
        ratio=r.num("ratio").flatMap{$0>0 ? $0:nil}
    }
}
struct TrendFeed {
    var items=[Trend]()
    var updated:Date?
    var exists=false
}

extension Library {
    static func trendCard(_ id:String)->String {"t-"+id}
    func trendFolder(_ p:Project)->URL {shared(p).appendingPathComponent("trends")}
    func trendFeedFile(_ p:Project)->URL {trendFolder(p).appendingPathComponent("feed.json")}
    func trendDecisionFile(_ p:Project)->URL {storage.appendingPathComponent(p.id+"-trends.json")}
    /// Feed paths are relative to the trends folder and must not leave it.
    func trendAsset(_ p:Project,_ path:String)->URL? {
        guard !path.isEmpty,!path.hasPrefix("/"),!path.contains("://"),!path.contains("\0") else {return nil}
        let folder=trendFolder(p)
        let url=folder.appendingPathComponent(path).standardizedFileURL
        return url.mediaKey.hasPrefix(folder.mediaKey+"/") ? url:nil
    }
    func trendFeed(_ p:Project) throws -> TrendFeed {
        let file=trendFeedFile(p)
        guard file.exists else {return TrendFeed()}
        guard let data=try? Data(contentsOf:file),
              let root=(try? JSONSerialization.jsonObject(with:data)) as? Row,
              let list=root["items"] as? [Any] else {
            throw Problem("Не удалось прочитать ленту трендов (feed.json). Сборщик перепишет её при следующем обновлении. Остальное приложение работает.")
        }
        var feed=TrendFeed(exists:true),seen=Set<String>()
        feed.updated=TrendFormat.date(root.str("updatedAt"))
        for case let row as Row in list {
            if let t=Trend(row),seen.insert(t.id).inserted {feed.items.append(t)}
        }
        return feed
    }
    private func rawDecisions(_ file:URL) throws -> Row {
        guard file.exists else {return [:]}
        guard let data=try? Data(contentsOf:file),let raw=(try? JSONSerialization.jsonObject(with:data)) as? Row else {
            throw Problem("Не удалось прочитать отметки по трендам. Файл сохранён без изменений.")
        }
        return raw
    }
    func trendDecisions(_ p:Project) throws -> [String:TrendDecision] {
        var result=[String:TrendDecision]()
        for (id,value) in try rawDecisions(trendDecisionFile(p)) {
            if let row=value as? Row,let status=TrendStatus(rawValue:row.str("status")),status != .new {
                result[id]=TrendDecision(status:status,at:row.str("at"))
            }
        }
        return result
    }
    /// One operation: the mark in `<project>-trends.json` and the plan card on the board.
    /// `status == nil` takes the mark back.
    func decideTrend(_ p:Project,_ t:Trend,_ status:TrendStatus?) throws -> (cards:[Card],note:String?) {
        let file=trendDecisionFile(p)
        try fm.createDirectory(at:storage,withIntermediateDirectories:true)
        return try locked(file) {
            var marks=try rawDecisions(file)
            let previous=(marks[t.id] as? Row)?.str("status")
            var note:String?
            let cards=try change(p) {state,cards in
                var plans=state["plans"] as? Index ?? [:],changes=state["changes"] as? Index ?? [:]
                var deleted=state["deleted"] as? [String] ?? []
                let id=t.cardID,existing=cards.first{$0.id==id}
                if status == .work {
                    if let existing {
                        if existing.removed {changes[id]=(changes[id] ?? [:]).plus(["removed":false])}
                    } else {
                        plans[id]=trendPlan(t,order:(cards.filter{$0.stage == .plan}.map(\.order).min() ?? 1)-1)
                    }
                    deleted.removeAll{$0==id}
                } else if previous == TrendStatus.work.rawValue,let existing,!existing.removed {
                    if existing.stage == .plan && existing.files.isEmpty && existing.sources.isEmpty {
                        changes[id]=(changes[id] ?? [:]).plus(["removed":true])
                    } else {note="Карточка уже в работе, оставил её на доске"}
                }
                state["plans"]=plans;state["changes"]=changes;state["deleted"]=deleted
            }
            if let status {marks[t.id]=["status":status.rawValue,"at":dayString()]} else {marks.removeValue(forKey:t.id)}
            let bytes=try JSONSerialization.data(withJSONObject:marks,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
            try bytes.write(to:file,options:.atomic)
            return (cards,note)
        }
    }
    private func trendPlan(_ t:Trend,order:Double)->Row {
        var notes=["Референс: "+t.url]
        if !t.author.isEmpty {notes.append("Автор: "+t.author)}
        notes.append("Просмотры: "+TrendFormat.grouped(t.views))
        if !t.publishedAt.isEmpty {notes.append("Дата: "+t.publishedAt)}
        if !t.summary.isEmpty {notes.append("Что в ролике: "+t.summary)}
        if !t.why.isEmpty {notes.append("Почему залетел: "+t.why)}
        let title=[t.ideaTitle,t.titleRu,t.title].first{!$0.isEmpty} ?? "Идея из тренда"
        return ["title":title,"description":t.idea,"pipeline":t.pipeline,"category":"","status":"plan","order":order,
                "notes":notes.joined(separator:"\n"),"trend":t.id,"reference":t.url]
    }
}

// MARK: - Text for numbers and dates

enum TrendFormat {
    static func plural(_ n:Int,_ one:String,_ few:String,_ many:String)->String {
        let a=abs(n)%100,b=a%10
        return a>=11 && a<=14 ? many:b==1 ? one:(2...4).contains(b) ? few:many
    }
    static func decimal(_ x:Double)->String {
        let s=String(format:"%.1f",x)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)):s).replacingOccurrences(of:".",with:",")
    }
    static func grouped(_ n:Int)->String {
        var s=String(abs(n)),out=""
        while s.count>3 {out=" "+s.suffix(3)+out;s=String(s.dropLast(3))}
        return (n<0 ? "-":"")+s+out
    }
    /// 1 234 567 → «1,2 млн», 846 123 → «846 тыс.»
    static func compact(_ n:Int)->String {
        if n<1000 {return String(n)}
        if n<10_000 {return decimal(Double(n/100)/10)+" тыс."}
        if n<1_000_000 {return String(n/1000)+" тыс."}
        if n<10_000_000 {return decimal(Double(n/100_000)/10)+" млн"}
        return String(n/1_000_000)+" млн"
    }
    static func ratio(_ r:Double)->String {"×"+(r>=10 ? String(Int(r.rounded())):decimal(r))}
    static func duration(_ s:Int)->String {String(format:"%d:%02d",s/60,s%60)}
    static func day(_ s:String)->Date? {
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd"
        return f.date(from:String(s.prefix(10)))
    }
    static func age(_ published:String,now:Date=Date())->String {
        guard let d=day(published) else {return ""}
        let cal=Calendar.current
        let days=cal.dateComponents([.day],from:cal.startOfDay(for:d),to:cal.startOfDay(for:now)).day ?? -1
        switch days {
        case ..<0:return ""
        case 0:return "сегодня"
        case 1:return "вчера"
        case 2..<7:return "\(days) "+plural(days,"день","дня","дней")+" назад"
        case 7..<30:
            let w=days/7
            return w==1 ? "неделю назад":"\(w) "+plural(w,"неделю","недели","недель")+" назад"
        case 30..<365:
            let mo=days/30
            return mo==1 ? "месяц назад":"\(mo) "+plural(mo,"месяц","месяца","месяцев")+" назад"
        default:
            let y=days/365
            return y==1 ? "год назад":"\(y) "+plural(y,"год","года","лет")+" назад"
        }
    }
    static func date(_ s:String)->Date? {
        if s.isEmpty {return nil}
        let iso=ISO8601DateFormatter()
        iso.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        if let d=iso.date(from:s) {return d}
        iso.formatOptions=[.withInternetDateTime]
        if let d=iso.date(from:s) {return d}
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss.SSS","yyyy-MM-dd'T'HH:mm:ss","yyyy-MM-dd'T'HH:mm","yyyy-MM-dd HH:mm:ss","yyyy-MM-dd HH:mm","yyyy-MM-dd"] {
            let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat=pattern
            if let d=f.date(from:s) {return d}
        }
        return nil
    }
    /// «Обновляется · 3 мин»
    static func updating(since:Date,now:Date=Date())->String {
        let minutes=max(0,Int(now.timeIntervalSince(since))/60)
        return "Обновляется · "+(minutes<1 ? "<1 мин":"\(minutes) мин")
    }
    static func updated(_ d:Date)->String {
        let f=DateFormatter();f.locale=Locale(identifier:"ru_RU");f.dateFormat="d MMMM, HH:mm"
        return "Обновлено "+f.string(from:d)
    }
}
func httpsLink(_ s:String)->URL? {
    guard let url=publicLink(s),url.scheme?.lowercased()=="https" else {return nil};return url
}

// MARK: - State of the page

enum TrendUpdate:Equatable {
    case idle
    case running(since:Date)
    case failed(String)
}
enum TrendSort:String,CaseIterable {
    case norm="Выше нормы",views="Просмотры",fresh="Свежие"
}
@MainActor final class TrendBoard:ObservableObject {
    @Published var feed=TrendFeed()
    @Published var decisions=[String:TrendDecision]()
    @Published var problem:String?
    @Published var tab=TrendStatus.new
    @Published var type=""
    @Published var platform=""
    @Published var sort=TrendSort.norm
    @Published var loaded=false
    @Published var update=TrendUpdate.idle
    @Published var canUpdate=false
    @Published var hasSummary=false
    @Published var showSummary=false
    @Published var summary=""
    private var stamp=[Double]()
    private var owned=false
    private(set) var folder=URL(fileURLWithPath:"/")
    private var project=Project.empty
    var updateScript:URL {folder.appendingPathComponent("update.sh")}
    var updateLog:URL {folder.appendingPathComponent("update.log")}
    var updateLast:URL {folder.appendingPathComponent("update-last.md")}
    var updateLock:URL {folder.appendingPathComponent("update.lock")}
    var isRunning:Bool {if case .running=update {return true};return false}
    func signature(_ m:Studio)->[Double] {[m.db.trendFeedFile(m.project),m.db.trendDecisionFile(m.project)].map(\.time)}
    /// `quiet`: the collector may be writing feed.json right now. A feed that cannot be read is skipped and retried on the next check.
    func load(_ m:Studio,quiet:Bool=false) {
        let sig=signature(m)
        var next=TrendFeed(),failure:String?
        do {next=try m.db.trendFeed(m.project)} catch {failure=error.localizedDescription}
        if quiet && failure != nil && feed.exists {return}
        if m.project.id != project.id {update = .idle;owned=false;showSummary=false}
        project=m.project;folder=m.db.trendFolder(m.project);stamp=sig
        feed=next;problem=failure
        do {decisions=try m.db.trendDecisions(m.project)} catch {decisions=[:];problem=problem ?? error.localizedDescription}
        loaded=true
        refreshUpdate(m)
    }
    func reloadIfChanged(_ m:Studio) {
        if m.project.id==project.id && signature(m) != stamp {load(m,quiet:isRunning)}
    }

    // MARK: Update (update.sh in the trends folder)

    /// The pid from update.lock if that process is alive. A lock older than six hours is treated as left over.
    private func liveLock()->Date? {
        let lock=updateLock
        guard let text=try? String(contentsOf:lock,encoding:.utf8),let pid=Int32(text.trimmingCharacters(in:.whitespacesAndNewlines)),pid>0 else {return nil}
        guard kill(pid,0)==0 || errno==EPERM else {return nil}
        let since=Date(timeIntervalSince1970:lock.time)
        return Date().timeIntervalSince(since)<6*3600 ? since:nil
    }
    /// Cheap check, called every few seconds: is there a script, is it running (also when it was started elsewhere), is there a summary.
    func refreshUpdate(_ m:Studio) {
        let can=fm.isExecutableFile(atPath:updateScript.path)
        if can != canUpdate {canUpdate=can}
        let has=updateLast.exists
        if has != hasSummary {hasSummary=has}
        guard !owned else {return}
        if let since=liveLock() {
            if !isRunning {update = .running(since:since)}
        } else if case .running(let since)=update {
            finishUpdate(m,since:since)
        }
    }
    func startUpdate(_ m:Studio) {
        guard canUpdate,!isRunning else {return}
        let start=Date(),script=updateScript
        update = .running(since:start);owned=true;showSummary=false
        let process=Process()
        process.executableURL=URL(fileURLWithPath:"/bin/bash")
        process.arguments=[script.path]
        process.currentDirectoryURL=folder
        process.standardInput=FileHandle.nullDevice;process.standardOutput=FileHandle.nullDevice;process.standardError=FileHandle.nullDevice
        process.terminationHandler={[weak self] p in
            let code=p.terminationReason == .exit ? p.terminationStatus:128+p.terminationStatus
            Task{@MainActor in self?.processEnded(m,code:code,since:start)}
        }
        // Not on the main thread. The process is not tied to the app: closing the app does not stop it.
        Task.detached {
            do {try process.run()} catch {
                let text=error.localizedDescription
                await MainActor.run{[weak self] in self?.owned=false;self?.update = .failed("Не запустился: "+text)}
            }
        }
    }
    private func processEnded(_ m:Studio,code:Int32,since:Date) {
        owned=false
        switch code {
        case 0:finishUpdate(m,since:since)
        case 3:update = .running(since:since)   // already running elsewhere: follow update.lock
        default:
            update = .failed("Код выхода "+String(code));load(m,quiet:true)
        }
    }
    private func finishUpdate(_ m:Studio,since:Date) {
        update = .idle
        load(m)
        guard updateLast.time>=since.timeIntervalSince1970-2,let text=try? String(contentsOf:updateLast,encoding:.utf8),
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        summary=text;showSummary=true
    }
    func openSummary() {
        guard let text=try? String(contentsOf:updateLast,encoding:.utf8) else {return}
        summary=text;showSummary=true
    }
    func openLog() {
        NSWorkspace.shared.open(updateLog.exists ? updateLog:folder)
    }
    func asset(_ path:String)->URL? {
        guard !path.isEmpty,!path.hasPrefix("/"),!path.contains("://"),!path.contains("\0") else {return nil}
        let url=folder.appendingPathComponent(path).standardizedFileURL
        return url.mediaKey.hasPrefix(folder.mediaKey+"/") ? url:nil
    }
    func status(_ t:Trend)->TrendStatus {decisions[t.id]?.status ?? .new}
    func count(_ s:TrendStatus)->Int {feed.items.filter{status($0)==s}.count}
    var types:[String] {["Интерактив","История","Другое"].filter{k in feed.items.contains{$0.type==k}}}
    var platforms:[String] {Array(Set(feed.items.map(\.platform).filter{!$0.isEmpty})).sorted()}
    var filtering:Bool {!type.isEmpty || !platform.isEmpty}
    func list(query:String,tab only:TrendStatus?=nil)->[Trend] {
        let text=query.trimmingCharacters(in:.whitespacesAndNewlines),want=only ?? tab
        let rows=feed.items.filter{t in
            status(t)==want && (type.isEmpty || t.type==type) && (platform.isEmpty || t.platform==platform) &&
            (text.isEmpty || t.search.localizedCaseInsensitiveContains(text))
        }
        return rows.sorted{a,b in
            switch sort {
            case .norm:
                if (a.ratio ?? -1) != (b.ratio ?? -1) {return (a.ratio ?? -1)>(b.ratio ?? -1)}
                if a.views != b.views {return a.views>b.views}
            case .views:
                if a.views != b.views {return a.views>b.views}
            case .fresh:
                if a.publishedAt != b.publishedAt {return a.publishedAt>b.publishedAt}
                if a.foundAt != b.foundAt {return a.foundAt>b.foundAt}
            }
            return a.id<b.id
        }
    }
    /// Returns false when the mark was not saved (an alert has been shown).
    @discardableResult func decide(_ m:Studio,_ t:Trend,_ status:TrendStatus?)->Bool {
        do {
            let result=try m.db.decideTrend(m.project,t,status)
            m.items=result.cards
            decisions=try m.db.trendDecisions(m.project);stamp=signature(m)
            let title=result.cards.first{$0.id==t.cardID}?.title ?? t.headline
            switch status {
            case .work?:m.say("В бэклоге: "+title)
            case .skip?:m.say("Мимо. Вернуть можно на вкладке «Мимо»")
            default:m.say(result.note ?? "Вернул в «Новые»")
            }
            return true
        } catch {m.fail(error);return false}
    }
}

// MARK: - Page

struct TrendRef:Identifiable {let id:String}

struct TrendsPage:View {
    @EnvironmentObject var m:Studio
    @StateObject private var board:TrendBoard
    @State private var detail:TrendRef?
    init(board:TrendBoard?=nil) {_board=StateObject(wrappedValue:board ?? TrendBoard())}
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            if board.loaded && (board.problem != nil || board.feed.items.isEmpty) && (board.canUpdate || board.isRunning) {
                HStack {Spacer(minLength:0);updateControls}
            }
            failure
            if let problem=board.problem {
                ContentUnavailableView {Label("Лента трендов недоступна",systemImage:"exclamationmark.triangle")} description: {Text(problem)} actions: {
                    Button("Повторить"){board.load(m)}
                }
            } else if board.loaded && board.feed.items.isEmpty {
                ContentUnavailableView("Трендов пока нет",systemImage:"flame",description:Text("Здесь будут ролики, которые залетели у других. Для проекта «"+m.project.name+"» подборки пока нет. Когда она появится, ролики окажутся здесь."))
            } else if board.loaded {
                ViewThatFits(in:.horizontal) {
                    toolbar(compact:false)
                    toolbar(compact:true)
                }
                let list=board.list(query:m.query)
                if list.isEmpty {empty}
                else {
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:176,maximum:232),spacing:15,alignment:.top)],spacing:15) {
                            ForEach(list) {t in
                                TrendCard(t:t,board:board,open:{detail=TrendRef(id:t.id)}).transition(.scale(scale:0.92).combined(with:.opacity))
                            }
                        }.padding(.bottom,18).padding(.horizontal,2).padding(.top,2)
                    }.scrollIndicators(.hidden)
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .task {
            board.load(m)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:3_000_000_000)
                if !Task.isCancelled {board.reloadIfChanged(m);board.refreshUpdate(m)}
            }
        }
        .sheet(item:$detail) {ref in
            TrendDetail(board:board,start:ref.id,close:{detail=nil}).environmentObject(m).preferredColorScheme(.light).tint(m.brand)
        }
        .sheet(isPresented:$board.showSummary) {
            TrendUpdateSummary(text:board.summary,close:{board.showSummary=false}).environmentObject(m).preferredColorScheme(.light).tint(m.brand)
        }
    }
    var empty:some View {
        let searching = !m.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || board.filtering
        return ContentUnavailableView(searching ? "Ничего не найдено":board.tab == .new ? "Новых трендов нет":board.tab == .work ? "Пока ничего не взято в работу":"Здесь пусто",
                                      systemImage:board.tab == .new ? "flame":board.tab == .work ? "tray.and.arrow.down":"tray",
                                      description:Text(searching ? "Смени фильтр или запрос.":board.tab == .new ? "Все ролики из подборки разобраны. Новые появятся после обновления." : ""))
    }
    var tabs:some View {
        HStack(spacing:6) {
            ForEach(TrendStatus.allCases,id:\.rawValue) {s in
                Button{withAnimation(.easeOut(duration:0.15)){board.tab=s}}label:{
                    HStack(spacing:5) {
                        Text(s.title)
                        Text(String(board.count(s))).opacity(0.62).monospacedDigit()
                    }.font(.system(size:13,weight:.medium)).fixedSize().padding(.horizontal,13).frame(height:31)
                    .foregroundStyle(s==board.tab ? .white:muted).background(s==board.tab ? ink:Color.white,in:Capsule())
                }.buttonStyle(.plain)
            }
        }
    }
    var updated:some View {
        Group {
            if let d=board.feed.updated {
                Text(TrendFormat.updated(d)).font(.system(size:11.5)).foregroundStyle(muted).lineLimit(1).fixedSize()
            }
        }
    }
    /// «Итог», «Обновлено …» and the update button. Without update.sh in the trends folder only the date remains.
    var updateControls:some View {
        HStack(spacing:11) {
            if board.hasSummary && !board.isRunning {
                Button{board.openSummary()}label:{
                    Label("Итог",systemImage:"doc.text").font(.system(size:11.5)).lineLimit(1).fixedSize()
                }.buttonStyle(.plain).foregroundStyle(muted).help("Итог последнего обновления")
            }
            updated
            if case .running(let since)=board.update {
                TimelineView(.periodic(from:.now,by:15)) {ctx in
                    HStack(spacing:7) {
                        ProgressView().controlSize(.small).scaleEffect(0.75).frame(width:14,height:14)
                        Text(TrendFormat.updating(since:since,now:ctx.date)).font(.system(size:13,weight:.medium)).lineLimit(1).monospacedDigit()
                    }.fixedSize().padding(.horizontal,13).frame(height:31).foregroundStyle(muted).surface(paper,10,edge:line)
                }
            } else if board.canUpdate {
                Button{board.startUpdate(m)}label:{
                    HStack(spacing:6) {Image(systemName:"arrow.clockwise");Text("Обновить").font(.system(size:13,weight:.medium)).lineLimit(1)}
                        .fixedSize().padding(.horizontal,13).frame(height:31).foregroundStyle(ink).contentShape(Rectangle())
                }.buttonStyle(.plain).surface(.white,10,edge:line).help("Запустить сбор трендов")
            }
        }
    }
    @ViewBuilder var failure:some View {
        if case .failed(let why)=board.update {
            HStack(spacing:9) {
                Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(Color(0xd64545))
                Text("Не обновилось").font(.system(size:13,weight:.semibold))
                Text(why).font(.system(size:12.5)).foregroundStyle(muted).lineLimit(1)
                Spacer(minLength:8)
                Button{board.openLog()}label:{Text("Открыть журнал").font(.system(size:13,weight:.medium)).fixedSize()}.buttonStyle(.plain).foregroundStyle(m.brand)
            }.padding(.horizontal,13).frame(height:38)
            .background(Color(0xd64545).opacity(0.09),in:RoundedRectangle(cornerRadius:12,style:.continuous))
        }
    }
    func toolbar(compact:Bool)->some View {
        Group {
            if compact {
                VStack(alignment:.leading,spacing:10) {
                    HStack(spacing:9) {tabs;Spacer(minLength:8);updateControls}
                    filters
                }
            } else {
                HStack(spacing:9) {tabs;filters;Spacer(minLength:8);updateControls}
            }
        }
    }
    var filters:some View {
        HStack(spacing:8) {
            chip("square.grid.2x2",board.type.isEmpty ? "Все типы":board.type,active:!board.type.isEmpty) {
                Button("Все типы"){board.type=""}
                Divider()
                ForEach(board.types,id:\.self) {k in Button(k){board.type=k}}
            }
            chip("play.rectangle",board.platform.isEmpty ? "Все площадки":board.platform,active:!board.platform.isEmpty) {
                Button("Все площадки"){board.platform=""}
                Divider()
                ForEach(board.platforms,id:\.self) {k in Button(k){board.platform=k}}
            }
            chip("arrow.up.arrow.down",board.sort.rawValue,active:false) {
                ForEach(TrendSort.allCases,id:\.rawValue) {s in Button(s.rawValue){board.sort=s}}
            }
        }
    }
    func chip<C:View>(_ icon:String,_ title:String,active:Bool,@ViewBuilder _ content:()->C)->some View {
        Menu {content()} label:{
            HStack(spacing:6) {Image(systemName:icon);Text(title).font(.system(size:13,weight:.medium)).lineLimit(1)}
                .padding(.horizontal,10).frame(height:31).foregroundStyle(active ? m.brand:ink)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(active ? m.brand:ink).padding(.horizontal,6).frame(height:31).surface(.white,10,edge:line)
    }
}

actor TrendThumbs {
    static let shared=TrendThumbs()
    final class Box:NSObject,@unchecked Sendable {let value:NSImage;init(_ i:NSImage){value=i}}
    private let cache=NSCache<NSString,Box>()
    init(){cache.countLimit=160}
    func image(_ url:URL)->Box? {
        let key=(url.path+"|"+String(url.time)) as NSString
        if let hit=cache.object(forKey:key) {return hit}
        let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:760,kCGImageSourceCreateThumbnailWithTransform:true]
        guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let img=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) else {return nil}
        let out=NSImage(cgImage:img,size:.zero)
        let box=Box(out)
        cache.setObject(box,forKey:key)
        return box
    }
}
struct PlatformBadge:View {
    let name:String
    var icon:String {
        switch name.lowercased() {case "youtube":"play.rectangle.fill";case "tiktok":"music.note";case "instagram":"camera.fill";default:"globe"}
    }
    var body:some View {
        HStack(spacing:4) {
            Image(systemName:icon).font(.system(size:9.5))
            Text(name.isEmpty ? "Видео":name).font(.system(size:11,weight:.semibold))
        }.padding(.vertical,5).padding(.horizontal,8).foregroundStyle(.white).background(.black.opacity(0.58),in:Capsule())
    }
}
struct TrendCover:View {
    let t:Trend
    let url:URL?
    @State private var image:NSImage?
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color(0x3a3566),Color(0x1c1d27)],startPoint:.top,endPoint:.bottom)
            if let image {Image(nsImage:image).resizable().scaledToFill()}
            else {Image(systemName:"play.rectangle").font(.system(size:30)).foregroundStyle(.white.opacity(0.35))}
        }.task(id:url?.path ?? "") {
            guard let url else {image=nil;return}
            let loaded=await TrendThumbs.shared.image(url)
            if !Task.isCancelled {image=loaded?.value}
        }
    }
}
struct TrendCard:View {
    let t:Trend
    @ObservedObject var board:TrendBoard
    let open:()->Void
    @EnvironmentObject var m:Studio
    @State private var hover=false
    var status:TrendStatus {board.status(t)}
    var byline:String {[t.author,TrendFormat.age(t.publishedAt)].filter{!$0.isEmpty}.joined(separator:" · ")}
    func decide(_ s:TrendStatus?) {_=withAnimation(.easeOut(duration:0.24)){board.decide(m,t,s)}}
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            do {
                Color.clear.aspectRatio(9.0/16.0,contentMode:.fill).frame(maxWidth:.infinity)
                    .overlay {GeometryReader{g in TrendCover(t:t,url:board.asset(t.thumb)).frame(width:g.size.width,height:g.size.height).clipped()}}
                    .overlay(alignment:.bottom) {
                        LinearGradient(stops:[.init(color:.black.opacity(0),location:0),.init(color:.black.opacity(0.10),location:0.3),.init(color:.black.opacity(0.42),location:0.65),.init(color:.black.opacity(0.76),location:1)],startPoint:.top,endPoint:.bottom).frame(height:170).allowsHitTesting(false)
                    }
                    .overlay(alignment:.topLeading){PlatformBadge(name:t.platform).padding(9)}
                    .overlay(alignment:.topTrailing) {
                        if let s=t.seconds {
                            Text(TrendFormat.duration(s)).font(.system(size:11,weight:.semibold)).monospacedDigit().padding(.vertical,5).padding(.horizontal,8)
                                .foregroundStyle(.white).background(.black.opacity(0.58),in:Capsule()).padding(9)
                        }
                    }
                    .overlay(alignment:.bottomLeading) {
                        VStack(alignment:.leading,spacing:6) {
                            Text(TrendFormat.compact(t.views)).font(.system(size:26,weight:.bold)).tracking(-0.6).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            if let r=t.ratio,r>=1 {
                                Text(TrendFormat.ratio(r)+" к норме").font(.system(size:11.5,weight:.bold)).padding(.vertical,3).padding(.horizontal,8)
                                    .foregroundStyle(ink).background(Color(0xf0a844),in:Capsule())
                            }
                        }.padding(11)
                    }
                    .contentShape(Rectangle()).onTapGesture(perform:open).help("Открыть")
            }
            VStack(alignment:.leading,spacing:7) {
                Text(t.headline).font(.system(size:15,weight:.semibold)).tracking(-0.25).lineLimit(2,reservesSpace:true).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:6) {
                    Text(byline).lineLimit(1)
                    Spacer(minLength:0)
                    if let c=t.comments {
                        Label(TrendFormat.compact(c),systemImage:"bubble.right").labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
                    }
                }.font(.system(size:12)).foregroundStyle(muted)
                if !t.idea.isEmpty {
                    Text(t.idea).font(.system(size:13)).lineSpacing(2).foregroundStyle(Color(0x747785)).lineLimit(3).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:2)
                actions
            }.padding(.horizontal,12).padding(.top,11).padding(.bottom,12)
        }
        .frame(maxWidth:.infinity,alignment:.leading).background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius:15,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(hover ? m.brand.opacity(0.6):Color.black.opacity(0.044),lineWidth:1).allowsHitTesting(false))
        .shadow(color:Color.black.opacity(hover ? 0.08:0.025),radius:hover ? 6:2,y:2)
        .onHover{hover=$0}
        .accessibilityElement(children:.contain).accessibilityLabel(t.headline)
    }
    @ViewBuilder var actions:some View {
        HStack(spacing:7) {
            switch status {
            case .new:
                TrendButton(title:"В работу",primary:true){decide(.work)}
                TrendButton(title:"Мимо",primary:false){decide(.skip)}.frame(width:62)
            case .work:
                TrendButton(title:"В бэклоге",primary:true){m.show(.board)}
                TrendButton(title:"Вернуть",primary:false){decide(nil)}.frame(width:74)
            case .skip:
                TrendButton(title:"Вернуть",primary:false){decide(nil)}
            }
        }
    }
}
struct TrendButton:View {
    let title:String
    let primary:Bool
    var big=false
    let action:()->Void
    @EnvironmentObject var m:Studio
    var body:some View {
        Button(action:action){
            Text(title).font(.system(size:big ? 14:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth:.infinity).frame(height:big ? 36:32)
                .foregroundStyle(primary ? Color.white:muted)
                .background(primary ? m.brand:paper,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: - Detail sheet

/// Arrow, W and X keys go through the physical key code, so they work in the Russian layout (Ц, Ч) too.
struct TrendKeys:NSViewRepresentable {
    var handle:(UInt16)->Bool
    @MainActor final class Monitor {
        var handle:(UInt16)->Bool
        private var token:Any?
        init(_ h:@escaping (UInt16)->Bool){handle=h}
        func attach(to anchor:NSView) {
            token=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self,weak anchor] event in
                guard let self,let window=anchor?.window,event.window===window,
                      event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty else {return event}
                return self.handle(event.keyCode) ? nil:event
            }
        }
        func detach(){if let token {NSEvent.removeMonitor(token)};token=nil}
    }
    func makeCoordinator()->Monitor {Monitor(handle)}
    func makeNSView(context:Context)->NSView {let v=NSView();context.coordinator.attach(to:v);return v}
    func updateNSView(_ v:NSView,context:Context){context.coordinator.handle=handle}
    static func dismantleNSView(_ v:NSView,coordinator:Monitor){coordinator.detach()}
}
struct TrendDetail:View {
    @ObservedObject var board:TrendBoard
    let close:()->Void
    @State private var current:String
    @EnvironmentObject var m:Studio
    init(board:TrendBoard,start:String,close:@escaping ()->Void){
        self.board=board;self.close=close;_current=State(initialValue:start)
    }
    var list:[Trend] {board.list(query:m.query)}
    var trend:Trend? {board.feed.items.first{$0.id==current}}
    var index:Int? {list.firstIndex{$0.id==current}}
    func go(_ step:Int) {
        guard let i=index,list.indices.contains(i+step) else {return}
        current=list[i+step].id
    }
    func decide(_ s:TrendStatus?) {
        guard let t=trend else {return}
        let before=list,i=before.firstIndex{$0.id==t.id} ?? 0
        guard board.decide(m,t,s) else {return}
        let after=list
        if after.isEmpty {close();return}
        if after.contains(where:{$0.id==t.id}) {current=after[min(i+1,after.count-1)].id}
        else {current=after[min(i,after.count-1)].id}
    }
    func key(_ code:UInt16)->Bool {
        switch code {
        case 123:go(-1)
        case 124:go(1)
        case 13:decide(.work)
        case 7:decide(.skip)
        default:return false
        }
        return true
    }
    var body:some View {
        Group {
            if let t=trend {content(t)} else {
                ContentUnavailableView("Ролик пропал из ленты",systemImage:"flame").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .padding(21).frame(width:min(940,(NSScreen.main?.visibleFrame.width ?? 1160)-92),height:min(708,(NSScreen.main?.visibleFrame.height ?? 875)-100))
        .background(Color(0xf7f7f9))
        .background(SheetOutsideClick{close()}.allowsHitTesting(false))
        .background(TrendKeys{key($0)}.allowsHitTesting(false))
    }
    func content(_ t:Trend)->some View {
        let status=board.status(t)
        return HStack(spacing:20) {
            media(t).frame(minWidth:300,maxWidth:.infinity)
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    PlatformBadge(name:t.platform).colorScheme(.dark)
                    Text(t.type).font(.system(size:12,weight:.medium)).foregroundStyle(muted)
                    Spacer()
                    if let i=index {Text(String(i+1)+" / "+String(list.count)).font(.system(size:12)).monospacedDigit().foregroundStyle(muted)}
                    Button{go(-1)}label:{Image(systemName:"chevron.left")}.buttonStyle(.plain).disabled((index ?? 0)==0).help("Предыдущий (←)")
                    Button{go(1)}label:{Image(systemName:"chevron.right")}.buttonStyle(.plain).disabled((index ?? 0)+1>=list.count).help("Следующий (→)")
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:15) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(t.headline).font(.system(size:20,weight:.bold)).tracking(-0.3).fixedSize(horizontal:false,vertical:true)
                            if !t.titleRu.isEmpty && t.title != t.titleRu && !t.title.isEmpty {
                                Text(t.title).font(.system(size:12.5)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                            }
                            Text([t.author,TrendFormat.age(t.publishedAt),t.publishedAt].filter{!$0.isEmpty}.joined(separator:" · ")).font(.system(size:12.5)).foregroundStyle(muted)
                        }
                        stats(t)
                        section("Что в ролике",t.summary)
                        section("Почему залетел",t.why)
                        if !t.idea.isEmpty || !t.ideaTitle.isEmpty {
                            VStack(alignment:.leading,spacing:6) {
                                Text("Идея для "+m.project.name).font(.system(size:12,weight:.semibold)).foregroundStyle(m.brand)
                                if !t.ideaTitle.isEmpty {Text(t.ideaTitle).font(.system(size:15,weight:.semibold)).fixedSize(horizontal:false,vertical:true)}
                                if !t.idea.isEmpty {Text(t.idea).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)}
                            }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(m.brand.opacity(0.08),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                        }
                    }.textSelection(.enabled).padding(.trailing,10)
                }
                Text(status == .work ? "В бэклоге на доске":status == .skip ? "Отмечено «Мимо»":"W / Ц — в работу · X / Ч — мимо · ← → листать")
                    .font(.system(size:11.5)).foregroundStyle(muted)
                HStack(spacing:9) {
                    Button{if let url=httpsLink(t.url) {NSWorkspace.shared.open(url)}}label:{
                        Label("Открыть оригинал",systemImage:"arrow.up.right.square").font(.system(size:13,weight:.medium)).lineLimit(1).fixedSize()
                    }.buttonStyle(.plain).foregroundStyle(httpsLink(t.url) == nil ? muted:m.brand).disabled(httpsLink(t.url)==nil)
                    Spacer()
                    Button("Закрыть"){close()}.keyboardShortcut(.cancelAction).opacity(0).frame(width:0,height:0)
                    switch status {
                    case .new:
                        TrendButton(title:"Мимо",primary:false,big:true){decide(.skip)}.frame(width:84)
                        TrendButton(title:"В работу",primary:true,big:true){decide(.work)}.frame(width:112)
                    case .work:
                        TrendButton(title:"Вернуть",primary:false,big:true){decide(nil)}.frame(width:96)
                        TrendButton(title:"Показать в бэклоге",primary:true,big:true){close();m.show(.board)}.frame(width:160)
                    case .skip:
                        TrendButton(title:"Вернуть",primary:false,big:true){decide(nil)}.frame(width:96)
                        TrendButton(title:"В работу",primary:true,big:true){decide(.work)}.frame(width:112)
                    }
                }
            }.frame(width:432)
        }
    }
    @ViewBuilder func media(_ t:Trend)->some View {
        Group {
            if let url=board.asset(t.clip),url.exists {Player(url:url).id(t.id)}
            else if let thumb=board.asset(t.thumb) {TrendCover(t:t,url:thumb).scaledToFit()}
            else {TrendCover(t:t,url:nil)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black,in:RoundedRectangle(cornerRadius:10)).clipShape(RoundedRectangle(cornerRadius:10))
    }
    func stats(_ t:Trend)->some View {
        func cell(_ value:String,_ label:String)->some View {
            VStack(alignment:.leading,spacing:3) {
                Text(value).font(.system(size:17,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                Text(label).font(.system(size:11)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        return HStack(spacing:8) {
            cell(TrendFormat.compact(t.views),"просмотры")
            cell(t.likes.map(TrendFormat.compact) ?? "—","лайки")
            cell(t.comments.map(TrendFormat.compact) ?? "—","комментарии")
            cell(t.ratio.map{TrendFormat.ratio($0)} ?? "—","к норме")
            if let s=t.seconds {cell(TrendFormat.duration(s),"длина")}
        }.padding(13).background(Color.white,in:RoundedRectangle(cornerRadius:12,style:.continuous))
    }
    @ViewBuilder func section(_ title:String,_ text:String)->some View {
        if !text.isEmpty {
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                Text(text).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

// MARK: - Update summary

struct TrendUpdateSummary:View {
    let text:String
    let close:()->Void
    @EnvironmentObject var m:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Итог обновления").font(.system(size:20,weight:.bold)).tracking(-0.3)
            ScrollView {
                TrendMarkdown(text:text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(15)
            }.background(Color.white,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            HStack {
                Spacer()
                Button("Закрыть"){close()}.keyboardShortcut(.cancelAction).opacity(0).frame(width:0,height:0)
                TrendButton(title:"Закрыть",primary:true,big:true){close()}.frame(width:112)
            }
        }
        .padding(21).frame(width:560,height:460).background(Color(0xf7f7f9))
        .background(SheetOutsideClick{close()}.allowsHitTesting(false))
    }
}
/// Headings, bullets and inline markdown (bold, links); the rest is plain text.
struct TrendMarkdown:View {
    let text:String
    func inline(_ s:String)->Text {
        if let a=try? AttributedString(markdown:s) {return Text(a)}
        return Text(s)
    }
    var body:some View {
        let lines=text.components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
        VStack(alignment:.leading,spacing:6) {
            ForEach(Array(lines.enumerated()),id:\.offset) {_,line in
                if line.isEmpty {Color.clear.frame(height:3)}
                else if line.hasPrefix("#") {
                    inline(String(line.drop{$0=="#" || $0==" "})).font(.system(size:15,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment:.firstTextBaseline,spacing:7) {
                        Text("•").foregroundStyle(muted)
                        inline(String(line.dropFirst(2))).fixedSize(horizontal:false,vertical:true)
                    }.font(.system(size:14))
                } else {inline(line).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)}
            }
        }
    }
}

// MARK: - Link to the source video on idea tiles and in the editor

struct ReferenceLink:View {
    let c:Card
    @EnvironmentObject var m:Studio
    var body:some View {
        if let url=httpsLink(c.raw.str("reference")) {
            Button{NSWorkspace.shared.open(url)}label:{
                Label("Референс",systemImage:"arrow.up.right.square").font(.system(size:12.5,weight:.medium))
            }.buttonStyle(.plain).foregroundStyle(m.brand).help(url.absoluteString)
        }
    }
}

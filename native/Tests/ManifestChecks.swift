import Foundation

// Entirely temporary, including GUI/CLI project lists, media and statuses.
@MainActor func checkManifests() throws {
    let root=fm.temporaryDirectory.appendingPathComponent("Content-"+UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:root)}
    let db=Library(root:root)
    func check(_ ok:Bool,_ msg:String,line:Int = #line)throws {
        if !ok {throw Problem("ManifestChecks:\(line) — "+msg)}
    }
    func write(_ url:URL,_ value:Any)throws {
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:value).write(to:url,options:.atomic)
    }
    func file(_ relative:String)throws ->URL {
        let url=root.appendingPathComponent(relative)
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("original".utf8).write(to:url)
        return url
    }
    let ui=Studio(root,test:true)
    try check(ui.projects.isEmpty && ui.fault.isEmpty && ui.live.isEmpty,"Пустая библиотека")
    let one:Row=["id":"demo","name":"Демо"]
    try write(db.manifest,[one])
    ui.poll()
    let p=ui.project
    try check(p.id=="demo" && p.dir.cleanPath==root.appendingPathComponent("media/demo/ready").cleanPath,"Автоподключение проекта")
    let item=db.items(p).appendingPathComponent("release/item.json")
    let final=try file("media/demo/items/release/movie.mp4")
    let source=try file("media/demo/items/release/raw/source.txt")
    let ref=try file("media/demo/references/Пример.md")
    let link=db.references(p).appendingPathComponent("Ссылка.md")
    try fm.createSymbolicLink(at:link,withDestinationURL:ref)
    try check(db.documents(p).count==1,"Повтор документа и ссылки")
    let plan:Row=["id":"episode","title":"Выпуск","status":"plan","files":[String]()]
    try write(item,plan)
    ui.poll()
    try check(ui.live.count==1 && ui.live.first?.kind == .idea,"Идея из CLI")
    var payload:Row=["id":"episode","title":"Выпуск","status":"ready","files":["movie.mp4"],
                     "sources":["raw","raw/source.txt",source.path],"references":["../../references/Пример.md"]]
    try write(item,payload)
    ui.poll()
    guard let c=ui.live.first else {throw Problem("Нет ролика")}
    try check(c.first?.cleanPath==final.cleanPath && c.stage == .ready && c.id=="episode" && c.sourceCount=="3",
              "Относительные пути, папки, файлы и референсы")
    try check(c.sources.last?.mediaKey==ref.mediaKey,"Путь к референсу")
    _=try db.save(p,id:c.id,fields:["status":"published","notes":"Проверено","views":744])
    payload["title"]="Выпуск 1"
    try write(item,payload)
    let reload=try db.load(p).first
    try check(reload?.title=="Выпуск 1" && reload?.stage == .published && reload?.notes=="Проверено" && reload?.raw.int("views")==744,
              "Повторный импорт затёр правки")
    let carousel=db.items(p).appendingPathComponent("slides/item.json")
    let a=try file("media/demo/items/slides/a.png"), b=try file("media/demo/items/slides/b.png")
    try write(carousel,["id":"slides","files":["b.png","a.png"],"title":"Карусель"] as Row)
    let slides=try db.load(p).first{$0.id=="slides"}
    try check(slides?.kind == .carousel && slides?.files.map(\.cleanPath)==[b.cleanPath,a.cleanPath],"Порядок слайдов")
    let film=try file("media/demo/ready/Из папки.MP4")
    let autoID="f-"+hashKey(film.lastPathComponent)
    _=try db.move(p,id:autoID,stage:.archive,before:nil)
    let alias=try file("media/demo/items/movie/Памятка.md")
    let proxy=alias.deletingLastPathComponent().appendingPathComponent("proxy.mp4")
    try fm.createSymbolicLink(at:proxy,withDestinationURL:film)
    try write(db.items(p).appendingPathComponent("movie/item.json"),["id":"alias","files":["proxy.mp4"],"sources":["Памятка.md"]] as Row)
    let list=try db.load(p)
    try check(list.count==3 && list.first{$0.id==autoID}?.stage == .archive && list.first{$0.id==autoID}?.sources.first?.cleanPath==alias.cleanPath,
              "Потерян ID или продублирован файл папки")
    let legacy=Project(id:"old",name:"Старый",folder:root.appendingPathComponent("old").path)
    try write(db.projectFile,[["id":legacy.id,"name":legacy.name,"folder":legacy.folder]])
    let added=try db.register("Новый",folder:nil)
    let projects=try db.projects(), config=try db.rows(db.manifest)
    try check(projects.map(\.id)==[p.id,added.id,legacy.id] && config.count==2,"Старые проекты продублированы")
    try check(added.dir.exists && db.sources(added).isDirectory && db.references(added).isDirectory,"Папки нового проекта")
    let old=try file("old/item.mov")
    let oldID="f-"+hashKey(old.lastPathComponent)
    guard let original=try db.load(legacy).first else {throw Problem("Нет ролика старой вкладки")}
    try fm.createDirectory(at:db.sourceFolder(legacy,card:original),withIntermediateDirectories:true)
    try check(try db.load(legacy).first{$0.id==oldID}?.sourceCount=="1","Папка исходников без item.json")
    try write(db.manifest,[["id":"..","name":"bad"]])
    do {_=try db.projects();throw NSError(domain:"Неверный ID принят",code:1)} catch is Problem {}
    try write(db.manifest,[] as [Row])
    try write(db.projectFile,[] as [Row])
    ui.refresh()
    try check(ui.project == .empty && ui.live.isEmpty && ui.fault.isEmpty,"Очистка списка проектов")
}

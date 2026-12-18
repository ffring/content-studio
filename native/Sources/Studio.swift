import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Page: String,CaseIterable {
    case board="Доска", trends="Тренды", library="Медиатека", stats="Статистика", research="Материалы"
    var icon:String {
        switch self {case .board:"rectangle.split.3x1";case .trends:"flame";case .library:"square.grid.2x2";case .stats:"chart.bar";case .research:"book"}
    }
}
enum Panel:Identifiable {
    case editor(Card?),newProject
    var id:String {switch self {case .editor(let c):c?.key ?? "new";case .newProject:"project"}}
}
@MainActor final class Studio:ObservableObject {
    var db:Library
    @Published var projects=[Project]()
    @Published var project=Project.empty
    @Published var items=[Card]()
    @Published var page=Page.board
    @Published var query=""
    @Published var kind=""
    @Published var pipeline=""
    @Published var stage=""
    @Published var panel:Panel?
    @Published var fault=""
    @Published var notice=""
    @Published var hidden:[String]=[]
    private var last:[Double]=[]
    private var lastProjects:[Double]=[]
    var projectSignature:[Double] {
        [db.manifest,db.projectFile,db.webCatalog,db.root.appendingPathComponent("native/Seeds")].map(\.time)
    }
    private var timer:Timer?
    private var banner:Task<Void,Never>?
    let test:Bool
    init(_ root:URL, test:Bool=false) {
        self.test=test
        db=Library(root:root)
        hidden=test ? []:(UserDefaults.standard.stringArray(forKey:"Hidden") ?? [])
        start()
        if !test {
            timer=Timer.scheduledTimer(withTimeInterval:4,repeats:true){ [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
        }
    }
    func start() {
        do {
            try db.prepare()
            try syncProjects()
        } catch {fault=error.localizedDescription}
    }
    func syncProjects() throws {
        projects=try db.projects()
        lastProjects=projectSignature
        if active.isEmpty {hidden=[]}
        if let current=active.first(where:{$0.id==project.id}) {
            project=current;reloadItems()
        } else if let first=active.first {
            let saved=test ? nil:UserDefaults.standard.string(forKey:"Current")
            select(active.first{$0.id==saved} ?? first)
        } else {
            project = .empty;items=[];reset();last=[];fault=""
        }
    }
    var active:[Project] {projects.filter{!hidden.contains($0.id)}}
    var live:[Card] {items.filter{!$0.removed}}
    var accent:Color {project.hue}
    var signature:[Double] {
        guard project != .empty else {return []}
        var watched=[db.stateURL(project),db.seeds(project),project.dir,db.items(project),db.references(project)]
        for folder in (try? db.itemDirectories(project)) ?? [] {
            watched.append(folder.appendingPathComponent("item.json"))
            watched.append(folder.appendingPathComponent("sources"))
        }
        return watched.map(\.time)
    }
    var shown:[Card] {
        let text=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return items.filter {c in
            if page == .library && stage=="removed" {if !c.removed {return false}}
            else {
                if c.removed {return false}
                if page == .library {
                    if stage.isEmpty && (c.stage == .archive || (c.stage == .plan && c.files.isEmpty)){return false}
                    if !stage.isEmpty && stage != c.stage.rawValue {return false}
                }
                if page == .stats && c.stage != .published {return false}
                if page == .board && c.stage == .archive {return false}
            }
            return (text.isEmpty || c.search.localizedCaseInsensitiveContains(text)) && (kind.isEmpty || kind==c.kind.rawValue) && (pipeline.isEmpty || pipeline==c.pipeline)
        }
    }
    func reset() {query="";kind="";pipeline="";stage=""}
    func show(_ value:Page){reset();page=value}
    func select(_ p:Project) {
        if project.id != p.id {items=[]}
        project=p;reset();notice=""
        if !test {UserDefaults.standard.set(p.id,forKey:"Current")}
        reloadItems()
    }
    func hide(_ p:Project) {
        guard active.count>1 else {return}
        hidden.append(p.id)
        if !test { UserDefaults.standard.set(hidden,forKey:"Hidden") }
        if project.id==p.id {select(active[0])}
        say("Вкладка скрыта. Вернуть её можно через «+».")
    }
    func restore(_ p:Project) {
        hidden.removeAll{$0==p.id}
        if !test {UserDefaults.standard.set(hidden,forKey:"Hidden")}
        select(p)
    }
    private func reloadItems() {
        do {items=try db.load(project);last=signature;fault=""}catch{fault=error.localizedDescription}
    }
    func refresh() {
        do {try syncProjects()} catch {fault=error.localizedDescription}
    }
    func poll() {
        guard panel==nil else {return}
        if projectSignature != lastProjects {refresh()}
        else if !projects.isEmpty && last != signature {reloadItems()}
    }
    func say(_ s:String){
        notice=s;banner?.cancel()
        banner=Task { try? await Task.sleep(nanoseconds:2_600_000_000); if !Task.isCancelled {notice=""} }
    }
    func fail(_ error:Error) {
        let alert=NSAlert();alert.messageText="Не удалось завершить действие";alert.informativeText=error.localizedDescription
        alert.runModal()
    }
    func move(_ c:Card,_ stage:Stage,before:String?=nil) {
        guard c.project==project.id else {return}
        do {items=try db.move(project,id:c.id,stage:stage,before:before);last=signature
            if stage != c.stage {say("Перемещено в «"+stage.name+"»")}
        }catch{fail(error)}
    }
    func receive(_ text:String,_ stage:Stage,_ before:String?)->Bool {
        guard let c=live.first(where:{"content-studio:"+$0.key==text}) else {return false}
        move(c,stage,before:before);return true
    }
    func remove(_ c:Card,trash:Bool=false) {
        if trash {
            let alert=NSAlert()
            alert.alertStyle = .warning
            alert.messageText="Переместить оригиналы в Корзину?"
            alert.informativeText="«"+c.title+"»\n\n"+c.files.map(\.path).joined(separator:"\n")+"\n\nФайлы исчезнут из исходных папок. Чтобы оставить их на диске, выбери «Убрать из библиотеки»."
            let b=alert.addButton(withTitle:"В Корзину");b.hasDestructiveAction=true;b.keyEquivalent=""
            let cancel=alert.addButton(withTitle:"Отмена");cancel.keyEquivalent="\r"
            guard alert.runModal() == .alertFirstButtonReturn else {return}
        }
        do {
            items=try db.removal(project,card:c,hide:!c.removed,trash:trash)
            panel=nil;last=signature
            say(trash ? "Оригиналы в Корзине":c.removed ? "Карточка восстановлена":"Карточка в «Медиатека → Удалённые»")
        } catch {fail(error)}
    }
    func reveal(_ urls:[URL]) {
        let valid=urls.filter{$0.exists}
        if valid.isEmpty {say("Файл не найден. Проверь исходную папку.");return}
        NSWorkspace.shared.activateFileViewerSelecting(valid)
    }
    func openFolder(_ url:URL,create:Bool=true) {
        guard project != .empty else {return}
        do {
            if !url.exists && create {try fm.createDirectory(at:url,withIntermediateDirectories:true)}
            guard url.isDirectory else {throw Problem("Не вижу папку «"+url.lastPathComponent+"». Проверь путь.")}
            NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:url.path)
        }catch{fail(error)}
    }
    func readyFolder() {
        let managed=project.dir.cleanPath.hasPrefix(db.root.cleanPath+"/")
        openFolder(project.dir,create:managed)
    }
    func openSources(_ c:Card) {
        guard c.project==project.id else{return}
        if c.sources.isEmpty {
            openFolder(db.sourceFolder(project,card:c))
            reloadItems()
        } else {
            let valid=c.sources.filter(\.exists)
            if valid.count==1,let dir=valid.first,dir.isDirectory {openFolder(dir,create:false)}
            else {reveal(valid)}
        }
    }
    func showSource(_ url:URL) {
        if url.isDirectory {openFolder(url,create:false)} else {reveal([url])}
    }
    func copy(_ s:String){
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(s,forType:.string);say("Скопировано")
    }
    func pick(_ carousel:Bool) {
        guard project != .empty else {return}
        let picker=NSOpenPanel()
        picker.allowsMultipleSelection=true;picker.canChooseDirectories=false
        picker.message=carousel ? "Выбери минимум два слайда. Порядок определяется именем файла.":"Выбери короткие ролики. Оригиналы останутся в своих папках."
        picker.allowedContentTypes=carousel ? [.image]:[.mpeg4Movie,.quickTimeMovie,UTType(filenameExtension:"m4v") ?? .mpeg4Movie]
        picker.prompt="Добавить"
        guard picker.runModal() == .OK else{return}
        add(picker.urls,group:carousel)
    }
    func add(_ urls:[URL],group:Bool) {
        do {let count=items.count
            items=try db.importFiles(project,urls:urls,group:group);last=signature;show(.board);say("Добавлено в «Готово» · "+String(items.count-count))
        }catch{fail(error)}
    }
}

enum Location {
    static var root:URL {
        if let path=UserDefaults.standard.string(forKey:"Root") {return URL(fileURLWithPath:path)}
        if let file=Bundle.main.url(forResource:"Source",withExtension:"txt"),let path=try? String(contentsOf:file,encoding:.utf8) {
            return URL(fileURLWithPath:path.trimmingCharacters(in:.whitespacesAndNewlines))
        }
        return URL(fileURLWithPath:fm.currentDirectoryPath)
    }
    @MainActor static func chooseFolder(_ title:String)->URL? {
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.canCreateDirectories=true;p.message=title;p.prompt="Выбрать"
        return p.runModal() == .OK ? p.url:nil
    }
}
#if !CHECK
@main struct ContentApp:App {
    @StateObject private var model=Studio(Location.root)
    init() {
        if CommandLine.arguments.contains("--check-library") {
            do {
                let db=Library(root:Location.root)
                let projects=try db.projects()
                if projects.isEmpty { print("Пока нет проектов") }
                for p in projects {
                    let cards=try db.load(p).filter{!$0.removed}
                    print(p.name,Stage.allCases.map{stage in cards.filter{$0.stage==stage}.count})
                    if CommandLine.arguments.contains("--sources") {
                        for c in cards {print(c.id,c.stage.rawValue,"Исходники",c.sourceCount,c.title)}
                    }
                }
                exit(0)
            } catch {print(error.localizedDescription);exit(1)}
        }
    }
    var body:some Scene {
        Window("Контент",id:"home") {
            Home().environmentObject(model)
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in if model.panel==nil {model.refresh()}}
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:1330,height:850)
        .commands {
            CommandGroup(replacing:.newItem) {
                Button("Новая идея"){model.panel = .editor(nil)}.keyboardShortcut("n").disabled(model.projects.isEmpty)
                Button("Добавить ролики…"){model.pick(false)}.keyboardShortcut("o").disabled(model.projects.isEmpty)
                Button("Добавить проект…"){model.panel = .newProject}.keyboardShortcut("n",modifiers:[.command,.shift])
            }
            CommandMenu("Проект") {
                ForEach(model.active){p in Button(p.name){model.select(p)}}
                Divider()
                Button("Показать папку «Готово»"){model.readyFolder()}.keyboardShortcut("g",modifiers:[.command,.shift]).disabled(model.projects.isEmpty)
                Button("Обновить"){model.refresh()}.keyboardShortcut("r")
            }
        }
    }
}
#endif

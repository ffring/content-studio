import Foundation
import CryptoKit
import Darwin

typealias Row = [String:Any]
typealias Index = [String:Row]
let fm = FileManager.default
func hashKey(_ s:String) -> String {
    SHA256.hash(data:Data(s.precomposedStringWithCanonicalMapping.utf8)).prefix(10).map{String(format:"%02x",$0)}.joined()
}
func dayString() -> String {
    let d = DateFormatter(); d.dateFormat = "yyyy-MM-dd"; return d.string(from: Date())
}
struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ s:String) { errorDescription=s }
}
extension Dictionary where Key == String, Value == Any {
    func str(_ name:String, _ fallback:String="") -> String { self[name] as? String ?? fallback }
    func num(_ name:String) -> Double? { (self[name] as? NSNumber)?.doubleValue }
    func int(_ name:String) -> Int? { (self[name] as? NSNumber)?.intValue }
    func plus(_ rhs:Row) -> Row { merging(rhs) { _,new in new } }
}
extension URL {
    var exists: Bool { fm.fileExists(atPath:path) }
    var cleanPath: String { standardizedFileURL.path.precomposedStringWithCanonicalMapping }
    var time: Double { (try? resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0 }
    var basename: String { deletingPathExtension().lastPathComponent }
}
enum Stage: String, CaseIterable {
    case plan, ready, published, archive
    var name:String { switch self { case .plan: "В планах";case .ready:"Готово";case .published:"Опубликовано";case .archive:"Архив" } }
    var icon:String { switch self { case .plan:"lightbulb.fill";case .ready:"checkmark.circle.fill";case .published:"paperplane.fill";case .archive:"archivebox.fill" } }
    static let board:[Stage] = [.plan,.ready,.published]
}
enum Kind: String, CaseIterable {
    case video = "Видео", carousel = "Карусели", idea = "Идеи"
    var icon:String {
        switch self {case .video:"play.fill"; case .carousel:"square.stack.fill"; case .idea:"sparkles"}
    }
    static func isVideo(_ file:URL) -> Bool {
        ["mp4","m4v","mov"].contains(file.pathExtension.lowercased())
    }
    static func isSlide(_ file:URL) -> Bool {
        ["png","jpg","jpeg","webp","heic","gif","avif","tiff"].contains(file.pathExtension.lowercased())
    }
    static func media(_ files:[URL]) -> Kind? {
        if files.count == 1, isVideo(files[0]) {return .video}
        if files.count >= 2, files.allSatisfy(isSlide), Set(files.map(\.cleanPath)).count == files.count {return .carousel}
        return nil
    }
}
struct Project: Identifiable,Hashable,Codable {
    var id:String
    var name:String
    var folder:String
    var dir:URL {URL(fileURLWithPath:folder)}
    var moon:Bool {id=="moonia"}
    static let empty = Project(id:"",name:"",folder:"")
}
struct Card:Identifiable {
    let raw:Row
    let files:[URL]
    let source:String
    let project:String
    let stamp:Double
    var id:String { raw.str("id") }
    var title:String {raw.str("title")}
    var caption:String {raw.str("caption")}
    var info:String {raw.str("description")}
    var notes:String {raw.str("notes")}
    var pipeline:String {raw.str("pipeline")}
    var category:String {raw.str("category")}
    var link:String {raw.str("link")}
    var stage:Stage { Stage(rawValue:raw.str("status")) ?? .ready }
    var removed:Bool {raw["removed"] as? Bool == true}
    var order:Double { raw.num("order") ?? 0 }
    var poster:Double {raw.num("posterTime") ?? 0.65}
    var first:URL? {files.first}
    let kind:Kind
    var sources=[URL]()
    var itemDirectory:URL?
    var sourceCount:String {
        let valid=sources.filter(\.exists).count
        return valid==sources.count ? String(valid) : "\(valid)/\(sources.count)"
    }
    mutating func link(_ item:MediaItem) {
        if itemDirectory == nil {itemDirectory=item.directory}
        var paths=Set(sources.map(\.mediaKey))
        for link in item.sources where paths.insert(link.mediaKey).inserted {sources.append(link)}
    }
    var teaser:String {
        var text=info.isEmpty ? caption:info
        if text.hasPrefix(title) {text=String(text.dropFirst(title.count))}
        return String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(200)).replacingOccurrences(of:"\n",with:" ")
    }
    var key:String { project + "/" + id }
    var search:String { [title,info,caption,category,pipeline,notes,first?.lastPathComponent ?? ""].joined(separator:" ") }
}
let metrics:[(String,String,String)] = [("views","Просмотры","eye"),("likes","Лайки","heart"),("shares","Пересылки","paperplane"),("saves","Сохранения","bookmark"),("comments","Комментарии","bubble.right")]
struct Library {
    let root:URL
    var data:URL {root.appendingPathComponent("data")}
    var storage:URL { data.appendingPathComponent("library") }
    var projectFile:URL {storage.appendingPathComponent("projects.json")}
    func stateURL(_ p:Project) -> URL {p.moon ? data.appendingPathComponent("board.json") : storage.appendingPathComponent(p.id+".json")}
    func seeds(_ p:Project) -> URL {root.appendingPathComponent("native/Seeds/"+p.id+".json")}
    func prepare() throws {
        guard root.isDirectory else {throw Problem("Папка библиотеки недоступна. Выбери её заново.")}
        try fm.createDirectory(at:storage,withIntermediateDirectories:true)
    }
    func read(_ p:Project) throws -> Row {
        let url=stateURL(p)
        guard url.exists else {return ["plans":Index(),"changes":Index(),"deleted":[String]()]}
        guard let r=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row,
              r["plans"] is Index,r["changes"] is Index,r["deleted"] is [String] else {
            throw Problem("Не удалось прочитать доску. Исходные данные сохранены без изменений.")
        }
        return r
    }
    func rows(_ url:URL) throws -> [Row] {
        guard let r=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [Row] else {throw Problem("Проверь формат каталога «"+url.lastPathComponent+"».")}
        return r
    }
    func scan(_ p:Project,state:Row) throws -> [Card] {
        let changes=state["changes"] as? Index ?? [:], deleted=Set(state["deleted"] as? [String] ?? [])
        let incoming=try mediaItems(p)
        var cards=[Card](), seen=Set<String>(), used=Set<String>()
        func add(_ base:Row,_ source:String,_ uid:String?=nil) throws {
            let file=base.str("file")
            let key=uid ?? base.str("id","v-"+hashKey(file))
            if deleted.contains(key) {return}
            var initial=base
            if (source=="web" || source=="plan"), file.isEmpty,
               let finished=incoming.first(where:{$0.id==key && !$0.files.isEmpty}) {
                initial=base.plus(finished.fields)
                initial["status"]=finished.fields.str("status","ready")
            }
            var r=initial.plus(changes[key] ?? [:])
            var files=(r["files"] as? [String] ?? []).map{URL(fileURLWithPath:$0)}
            let fn=r.str("file")
            if !fn.isEmpty {files=[p.dir.appendingPathComponent(fn)]}
            // Old imports remain intact in the user's state, outside the media library.
            let idea=files.isEmpty && (source=="plan" || source=="web" || (source=="agent" && base.str("status")=="plan"))
            guard let kind:Kind = idea ? .idea : Kind.media(files) else {return}
            guard !key.isEmpty, seen.insert(key).inserted else {throw Problem("Два материала имеют один идентификатор. Проверь "+key)}
            for f in files { used.insert(f.mediaKey) }
            r["id"]=key
            if r["status"] == nil {r["status"]=files.isEmpty ? "plan":"ready"}
            if r["order"] == nil {r["order"]=Double(cards.count+1)}
            if r["pipeline"] == nil {r["pipeline"]=p.moon ? "Интерактив" : "Ролик"}
            if r["title"] == nil {r["title"]=files.first?.basename ?? "Идея"}
            cards.append(Card(raw:r,files:files,source:source,project:p.id,stamp:files.first?.time ?? 0,kind:kind))
        }
        if p.moon && webCatalog.exists {
            for r in try rows(webCatalog) {try add(r,"web")}
        }
        for (key,row) in (state["plans"] as? Index ?? [:]).sorted(by:{$0.key<$1.key}) {try add(row,"plan",key)}
        if seeds(p).exists {for r in try rows(seeds(p)){try add(r,"seed")}}
        for (key,row) in (state["imported"] as? Index ?? [:]).sorted(by:{$0.key<$1.key}) {try add(row,"imported",key)}
        if p.dir.exists {
            let files=try fm.contentsOfDirectory(at:p.dir,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles])
            for f in files.sorted(by:{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}) {
                guard Kind.isVideo(f), !used.contains(f.mediaKey),
                      let attr=try? f.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]), attr.isRegularFile==true, attr.isSymbolicLink != true else {continue}
                let web=p.moon && f.pathExtension.lowercased()=="mp4"
                let id=(web ? "v-" : "f-")+hashKey(f.lastPathComponent)
                try add(["file":f.lastPathComponent.precomposedStringWithCanonicalMapping,"category":Kind.video.rawValue,
                         "pipeline":web ? "Интерактив":"Ролик","status":"ready","order":-f.time/1e6],"auto",id)
            }
        }
        // Existing web, seed, imported and folder cards own their IDs and user status.
        // A matching agent item contributes source links instead of a duplicate.
        var byID=Dictionary(uniqueKeysWithValues:cards.indices.map{(cards[$0].id,$0)})
        var byMedia=[Set<String>:Int]()
        for i in cards.indices where !cards[i].files.isEmpty {
            byMedia[Set(cards[i].files.map(\.mediaKey))]=i
        }
        for item in incoming where !deleted.contains(item.id) {
            let paths=Set(item.files.map(\.mediaKey))
            if let index=byID[item.id] ?? byMedia[paths] {
                cards[index].link(item)
            } else if !paths.isEmpty || (item.fields.str("status")=="plan" && !item.fields.str("title").isEmpty) {
                let index=cards.count
                try add(item.fields,"agent",item.id)
                guard cards.indices.contains(index) else {continue}
                cards[index].link(item)
                byID[item.id]=index
                if !paths.isEmpty {byMedia[paths]=index}
            }
        }
        return cards.sorted{a,b in a.order==b.order ? a.id<b.id : a.order<b.order}
    }
    func load(_ p:Project) throws -> [Card] {try scan(p,state:read(p))}
    func change(_ p:Project,_ apply:(inout Row,[Card]) throws -> Void) throws -> [Card] {
        // Python and Swift share this short lock only for read-modify-write transactions.
        let file=stateURL(p)
        return try locked(file) {
            var state=try read(p)
            let before=try scan(p,state:state)
            try apply(&state,before)
            let after=try scan(p,state:state)
            let output=try JSONSerialization.data(withJSONObject:state,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
            if file.exists {try Data(contentsOf:file).write(to:file.appendingPathExtension("bak"),options:.atomic)}
            try output.write(to:file,options:.atomic)
            return after
        }
    }
    func save(_ p:Project,id:String?,fields:Row,attach:String?=nil) throws -> [Card] {
        try change(p) { state,cards in
            var changes=state["changes"] as? Index ?? [:], plans=state["plans"] as? Index ?? [:]
            var patch=fields
            let target=cards.first{$0.id==id}
            if id != nil && target == nil {throw Problem("Карточка переместилась или была удалена. Обнови доску.")}
            if let attach {
                guard let donor=cards.first(where:{$0.id==attach && !$0.removed && $0.source=="auto"}),target?.files.isEmpty==true,let first=donor.first else { throw Problem("Файл уже привязан. Обнови список.") }
                patch["file"]=first.lastPathComponent.precomposedStringWithCanonicalMapping
                patch["status"]=donor.stage == .published ? "published":"ready"
                if let overrides=changes.removeValue(forKey:attach) {
                    var extras=[String]()
                    for (k,v) in overrides where !["order","status","file"].contains(k) {
                        if (patch[k]==nil && target?.raw[k]==nil) || (patch[k] as? String) == "" || patch[k] is NSNull {
                            patch[k]=v
                        } else if !(v is NSNull) && String(describing:v) != String(describing:patch[k] ?? target?.raw[k] ?? "") {extras.append(k+" — "+String(describing:v))}
                    }
                    if !extras.isEmpty {patch["notes"]=([patch.str("notes",target?.notes ?? "")]+extras).joined(separator:"\n")}
                }
            }
            if patch.str("status")=="published",patch.str("publishedAt",target?.raw.str("publishedAt") ?? "").isEmpty {patch["publishedAt"]=dayString()}
            if let id {changes[id]=(changes[id] ?? [:]).plus(patch)}
            else {
                patch["order"]=(cards.filter{$0.stage == .plan}.map(\.order).min() ?? 1)-1
                patch["status"]="plan";plans["p-"+UUID().uuidString]=patch
            }
            state["plans"]=plans;state["changes"]=changes
        }
    }
    func move(_ p:Project,id:String,stage:Stage,before:String?) throws -> [Card] {
        try change(p) {state,cards in
            guard let original=cards.first(where:{$0.id==id}) else {throw Problem("Нет выбранной карточки.")}
            if id==before{return}
            var all=cards.filter{$0.stage==stage && $0.id != id}
            let i=all.firstIndex{$0.id==before} ?? all.count
            all.insert(original,at:i)
            var changes=state["changes"] as? Index ?? [:]
            for (n,c) in all.enumerated() {
                var patch=changes[c.id] ?? [:]
                patch["order"]=Double(n+1)
                if c.id==id {
                    patch["status"]=stage.rawValue
                    if stage == .published && original.raw.str("publishedAt").isEmpty {patch["publishedAt"]=dayString()}
                }
                changes[c.id]=patch
            }
            state["changes"]=changes
        }
    }
    func importFiles(_ p:Project,urls:[URL],group:Bool) throws -> [Card] {
        try change(p) { state,cards in
            guard urls.allSatisfy(group ? Kind.isSlide : Kind.isVideo) else {
                throw Problem(group ? "Для карусели выбери только изображения." : "Выбери ролики MP4, MOV или M4V.")
            }
            var imports=state["imported"] as? Index ?? [:]
            let known=Set(cards.flatMap{$0.files.map(\.cleanPath)})
            var unique=known
            let candidates=urls.filter{ url in
                guard url.isFileURL, let attr=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                      attr.isRegularFile==true,attr.isSymbolicLink != true else {return false}
                return unique.insert(url.cleanPath).inserted
            }
            guard !candidates.isEmpty else {throw Problem("Эти материалы уже на доске или формат файла не поддерживается.")}
            guard !group || candidates.count>=2 else {throw Problem("Для карусели выбери минимум два новых изображения.")}
            let order=(cards.filter{$0.stage == .ready}.map(\.order).min() ?? 1)-1
            for (n,files) in (group ? [candidates.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}]:candidates.map{[$0]}).enumerated(){
                let file=files[0]
                let type=group ? "Карусель":"Ролик"
                let item:Row=["title":group ? file.deletingLastPathComponent().lastPathComponent:file.basename,"status":"ready","files":files.map(\.path),"pipeline":type,"category":type,"order":order+Double(n)/Double(candidates.count)]
                imports["i-"+UUID().uuidString]=item
            }
            state["imported"]=imports
        }
    }
}

extension Library {
    func removal(_ p:Project,card:Card,hide:Bool,trash:Bool=false) throws -> [Card] {
        var moved=[(URL,URL)]()
        do {
            return try change(p) { state,cards in
                guard let current=cards.first(where:{$0.id==card.id}),current.files==card.files else {
                    throw Problem("Карточка изменилась, обнови доску.")
                }
                var edits=state["changes"] as? Index ?? [:]
                if trash {
                    let urls=Array(Set(current.files.filter{$0.exists}))
                    guard hide,!urls.isEmpty else {throw Problem("Файлы уже перемещены.")}
                    var shared=Set(cards.filter{$0.id != card.id}.flatMap{$0.files.map(\.mediaKey)})
                    shared.formUnion(cards.flatMap{$0.sources.map(\.mediaKey)})
                    for other in try projects() where other.id != p.id {
                        shared.formUnion(try load(other).flatMap{($0.files+$0.sources).map(\.mediaKey)})
                    }
                    guard urls.allSatisfy({ !shared.contains($0.mediaKey) }) else {
                        throw Problem("Этот файл используется другими карточками. Можно убрать карточку из библиотеки, оставив общий файл на месте.")
                    }
                    for f in urls {
                        let r=try f.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                        guard r.isRegularFile==true,r.isSymbolicLink != true,Kind.isVideo(f) || Kind.isSlide(f) else {throw Problem("Убрать можно только обычные файлы контента.")}
                    }
                    for f in urls {
                        var out:NSURL?
                        try fm.trashItem(at:f,resultingItemURL:&out)
                        if let out {moved.append((f,out as URL))}
                    }
                }
                edits[card.id]=(edits[card.id] ?? [:]).plus(["removed":hide])
                state["changes"]=edits
            }
        } catch {
            for (original,trashed) in moved where !original.exists {try? fm.moveItem(at:trashed,to:original)}
            throw error
        }
    }
}

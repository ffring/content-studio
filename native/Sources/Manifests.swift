import Foundation
import Darwin

// All paths stored by the agent are relative to the containing item.json.
// Project folders in projects.json are relative to the library root instead.
struct MediaItem {
    let id:String
    let directory:URL
    let fields:Row
    let files:[URL]
    let sources:[URL]
}
extension URL {
    var mediaKey:String {resolvingSymlinksInPath().cleanPath}
    var isDirectory:Bool {(try? resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true}
    func resolving(_ path:String)->URL {
        if path.hasPrefix("/") {return URL(fileURLWithPath:path).standardizedFileURL}
        return appendingPathComponent(path).standardizedFileURL
    }
}
extension Library {
    static func validID(_ id:String)->Bool {
        !id.isEmpty && id==id.trimmingCharacters(in:.whitespacesAndNewlines) && !id.hasPrefix(".") &&
        !id.contains("/") && !id.contains("\\") && id.rangeOfCharacter(from:.controlCharacters) == nil
    }
    var media:URL {root.appendingPathComponent("media")}
    var manifest:URL {media.appendingPathComponent("projects.json")}
    var webCatalog:URL {root.appendingPathComponent("studio/catalog.json")}
    func shared(_ p:Project)->URL {media.appendingPathComponent(p.id)}
    func items(_ p:Project)->URL {shared(p).appendingPathComponent("items")}
    func sources(_ p:Project)->URL {shared(p).appendingPathComponent("sources")}
    func references(_ p:Project)->URL {shared(p).appendingPathComponent("references")}
    func sourceFolder(_ p:Project,card:Card)->URL {
        let id=Self.validID(card.id) ? card.id : "item-"+hashKey(card.id)
        return (card.itemDirectory ?? items(p).appendingPathComponent(id)).appendingPathComponent("sources")
    }
    private func configured() throws -> [Row] {
        if manifest.exists {return try rows(manifest)}
        var fallback=[Row]()
        if webCatalog.exists || root.appendingPathComponent("native/Seeds/moonia.json").exists {
            fallback.append(["id":"moonia","name":"Moonia","folder":"Готово"])
        }
        if root.appendingPathComponent("native/Seeds/iskra.json").exists {
            fallback.append(["id":"iskra","name":"Искра","folder":"Проекты/Искра/Готово"])
        }
        return fallback
    }
    func projects() throws -> [Project] {
        var projects=[Project](), ids=Set<String>(), folders=Set<String>()
        func append(_ row:Row, legacy:Bool) throws {
            let id=row.str("id"), name=row.str("name").trimmingCharacters(in:.whitespacesAndNewlines)
            guard Self.validID(id),id.lowercased() != "projects",!name.isEmpty else {
                throw Problem("Проверь имя и идентификатор проекта в projects.json.")
            }
            let folder=row.str("folder")
            guard !folder.contains("://"),!folder.contains("\0") else {throw Problem("Проверь локальный путь для «"+name+"».")}
            let url=root.resolving(folder.isEmpty ? "media/"+id+"/ready":folder)
            guard !ids.contains(id.lowercased()), !folders.contains(url.mediaKey) else {
                if legacy {return}
                throw Problem("Повторяется идентификатор или папка проекта «"+name+"».")
            }
            ids.insert(id.lowercased());folders.insert(url.mediaKey)
            projects.append(Project(id:id,name:name,folder:url.path))
        }
        for row in try configured() {try append(row,legacy:false)}
        if projectFile.exists {for row in try rows(projectFile) {try append(row,legacy:true)}}
        return projects
    }
    func register(_ name:String,folder:URL?) throws -> Project {
        try fm.createDirectory(at:media,withIntermediateDirectories:true)
        return try locked(manifest) {
            let title=name.trimmingCharacters(in:.whitespacesAndNewlines)
            let id=UUID().uuidString.lowercased()
            let path=folder?.path ?? "media/"+id+"/ready"
            let dir=root.resolving(path)
            let all=try projects()
            guard !title.isEmpty,!all.contains(where:{$0.name.caseInsensitiveCompare(title) == .orderedSame || $0.dir.mediaKey==dir.mediaKey}) else {
                throw Problem("Укажи другое название и отдельную папку проекта.")
            }
            var config=try configured()
            let item=Project(id:id,name:title,folder:dir.path)
            config.append(["id":id,"name":title,"folder":path])
            let bytes=try JSONSerialization.data(withJSONObject:config,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
            if folder==nil {try fm.createDirectory(at:dir,withIntermediateDirectories:true)}
            for url in [sources(item),references(item),items(item)] {try fm.createDirectory(at:url,withIntermediateDirectories:true)}
            try bytes.write(to:manifest,options:.atomic)
            return item
        }
    }
    func locked<T>(_ file:URL,_ action:() throws -> T) throws -> T {
        let fd=open(file.path+".lock",O_CREAT|O_RDWR,0o600)
        guard fd>=0 else {throw Problem("Нет доступа к данным проекта.")}
        defer {close(fd)}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else {throw Problem("Доска обновляется. Повтори действие через секунду.")}
        defer {flock(fd,LOCK_UN)}
        return try action()
    }
    func itemDirectories(_ p:Project)throws -> [URL] {
        let dir=items(p)
        guard dir.exists else {return []}
        return try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey],options:.skipsHiddenFiles)
            .filter{$0.isDirectory && (try? $0.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true}
            .sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    }
    func mediaItems(_ p:Project)throws -> [MediaItem] {
        var result=[MediaItem]()
        for directory in try itemDirectories(p) {
            let url=directory.appendingPathComponent("item.json")
            let folder=directory.appendingPathComponent("sources")
            if !url.exists {
                if folder.isDirectory {
                    result.append(MediaItem(id:directory.lastPathComponent,directory:directory,fields:[:],files:[],sources:[folder]))
                }
                continue
            }
            let issue=Problem("Проверь описание в "+url.path)
            guard var fields=try? JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row else {throw issue}
            let id=fields.str("id",directory.lastPathComponent)
            guard Self.validID(id) else {throw issue}
            func paths(_ key:String) throws -> [URL] {
                guard let v=fields[key] else {return []}
                guard let list=v as? [String],list.allSatisfy({!$0.isEmpty && !$0.contains("\0") && !$0.contains("://")}) else {throw issue}
                return list.map{directory.resolving($0)}
            }
            let files=try paths("files")
            var links=try paths("sources") + paths("references")
            if folder.isDirectory && links.isEmpty {links.append(folder)}
            guard files.isEmpty || Kind.media(files) != nil else {throw issue}
            fields["id"]=id
            fields["files"]=files.map(\.path)
            fields.removeValue(forKey:"file")
            result.append(MediaItem(id:id,directory:directory,fields:fields,files:files,sources:links))
        }
        return result
    }
}

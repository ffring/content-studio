import AppKit
import SwiftUI

struct StatsPage:View {
    @EnvironmentObject var m:Studio
    var body:some View {
        let cards=m.shown
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12){
                ForEach(metrics,id:\.0) { key,label,icon in
                    let values=cards.compactMap{$0.raw.int(key)}
                    VStack(alignment:.leading,spacing:11){
                        Label(label,systemImage:icon).foregroundStyle(Color.dim)
                        Text(values.isEmpty ? "—":values.reduce(0,+).formatted()).font(.system(size:25,weight:.semibold)).monospacedDigit()
                    }.padding(17).frame(maxWidth:.infinity,alignment:.leading).surface(.panelFill)
                }
            }
            Text("Опубликовано · "+String(cards.count)).font(.title3.bold())
            Text(cards.isEmpty ? (m.query.isEmpty && m.kind.isEmpty && m.pipeline.isEmpty ? "Когда ролик или карусель выйдет, перетащи карточку в «Опубликовано».":"Публикаций по этому фильтру нет.") : "Открой карточку, чтобы внести показатели. Прочерк означает, что данных пока нет.").foregroundStyle(.secondary)
            HStack {Text("Публикация");Spacer();ForEach(metrics,id:\.0){_,label,_ in Text(label).frame(width:92,alignment:.trailing)}}.padding(.horizontal,15).foregroundStyle(Color.dim)
            ScrollView {
                LazyVStack(spacing:5) {
                    ForEach(cards){c in
                        Button{m.panel = .editor(c)}label:{
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(c.title).fontWeight(.medium).lineLimit(1)
                                    Text(c.raw.str("publishedAt")+"  ·  "+c.pipeline).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                ForEach(metrics,id:\.0){key,_,_ in
                                    Text(c.raw.int(key)?.formatted() ?? "—").monospacedDigit().frame(width:92,alignment:.trailing)
                                }
                            }.padding(15).surface(.white,10)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
extension Library {
    func documents(_ p:Project)->[URL] {
        func contents(_ dir:URL)->[URL] {
            (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        }
        let top=contents(references(p))
        // The CLI puts copied reference files in a SHA-256 directory.
        let links=top+top.filter{entry in
            let name=entry.lastPathComponent
            return entry.isDirectory && name.count==64 && name.allSatisfy(\.isHexDigit)
        }.flatMap(contents)
        var urls=links.filter{["md","webloc"].contains($0.pathExtension.lowercased())}
            .sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        if p.moon {
            urls += ["research/Moonly.md","research/Матрица форматов Moonia.md","production/life/README.md"].map{root.appendingPathComponent($0)}
        }
        urls.append(root.appendingPathComponent("native/Seeds/"+p.id+".md"))
        var seen=Set<String>()
        return urls.filter{$0.exists && !$0.isDirectory && seen.insert($0.mediaKey).inserted}
    }
}
struct Resources:View {
    @EnvironmentObject var m:Studio
    @State var selected=0
    var docs:[URL] {m.db.documents(m.project)}
    func link(_ url:URL) -> URL? {
        guard let data=try? Data(contentsOf:url),
              let item=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              let address=item["URL"] as? String else {return nil}
        return publicLink(address)
    }
    func title(_ url:URL)->String {
        if url.basename==m.project.id {return "Состав медиатеки"}
        if url.cleanPath==m.db.root.appendingPathComponent("production/life/README.md").cleanPath {return "История из жизни"}
        return url.basename
    }
    var body:some View {
        let files=docs.sorted{a,b in a.pathExtension.lowercased()=="md" && b.pathExtension.lowercased() != "md"}
        HStack(alignment:.top,spacing:20){
            VStack(alignment:.leading,spacing:13) {
                Text("Материалы проекта").font(.headline).padding(.bottom,3)
                ScrollView {
                    VStack(alignment:.leading,spacing:5) {
                        ForEach(files.indices,id:\.self){idx in
                            let file=files[idx]
                            if file.pathExtension.lowercased()=="webloc" {
                                if let url=link(file) {
                                    Link(destination:url) {
                                        Label(title(file),systemImage:"arrow.up.right.square").padding(10)
                                    }
                                }
                            } else {
                                Button{selected=idx}label:{
                                    Label(title(file),systemImage:"doc.text")
                                       .frame(maxWidth:.infinity,alignment:.leading).padding(10)
                                       .background(selected==idx ? m.brand.opacity(0.14):.clear,in:RoundedRectangle(cornerRadius:8))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                let export=m.db.root.appendingPathComponent("research/moonly-ig-month-2026-11.tsv")
                if m.project.moon && export.exists {
                    Button("Выгрузка Moonly",systemImage:"tablecells"){m.reveal([export])}.buttonStyle(.plain)
                }
                Button("Референсы",systemImage:"photo.on.rectangle.angled"){m.openFolder(m.db.references(m.project))}.buttonStyle(.plain)
                Spacer()
                Button("Папка для новых файлов",systemImage:"folder"){m.readyFolder()}
            }.padding(16).frame(width:254).surface(.panelFill)
            if files.indices.contains(selected) && files[selected].pathExtension.lowercased()=="md" {
                let current=files[selected]
                VStack(alignment:.leading,spacing:15){
                    HStack {
                        Text(title(current)).font(.title2.bold())
                        Spacer()
                        Button("Показать в Finder",systemImage:"folder"){m.reveal([current])}
                    }
                    ScrollView {
                        let src=(try? String(contentsOf:current,encoding:.utf8)) ?? ""
                        VStack(alignment:.leading,spacing:12){
                            ForEach(Array(src.split(separator:"\n").enumerated()),id:\.offset){_,s in
                                let text=String(s)
                                if !text.hasPrefix("|---") && !text.hasPrefix("| ---") {
                                    let content=text.hasPrefix("#") ? String(text.drop(while:{$0=="#" || $0==" "})) : text
                                    let rendered=(try? AttributedString(markdown:content,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(content)
                                    Text(rendered).font(text.hasPrefix("#") ? .system(size:17,weight:.bold):.system(size:14)).lineSpacing(4)
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                }
                            }
                        }.textSelection(.enabled).padding(.trailing,15)
                    }.id(selected)
                }.padding(19).surface(.white)
            } else {ContentUnavailableView("Материалов пока нет",systemImage:"book")}
        }
    }
}

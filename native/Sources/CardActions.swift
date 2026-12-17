import SwiftUI
func publicLink(_ s:String)->URL? {
    guard let url=URL(string:s),["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil else {return nil};return url
}
struct CardActions:View {
    @EnvironmentObject var m:Studio
    let c:Card
    var body:some View {
        Button("Открыть карточку",systemImage:"square.and.pencil"){m.panel = .editor(c)}
        if !c.files.isEmpty {Button("Показать в Finder",systemImage:"folder"){m.reveal(c.files)}}
        Button("Исходники · "+c.sourceCount,systemImage:"folder.badge.gearshape"){m.openSources(c)}
        if !c.caption.isEmpty {Button("Скопировать текст",systemImage:"doc.on.doc"){m.copy(c.caption)}}
        Divider()
        if !c.removed {
            ForEach(Stage.allCases.filter{$0 != c.stage},id:\.rawValue){s in Button(s.name,systemImage:s.icon){m.move(c,s)}}
            Divider()
            Button("Убрать из библиотеки",systemImage:"minus.circle"){m.remove(c)}
        }else{Button("Восстановить карточку"){m.remove(c)}}
        if !c.files.isEmpty {Button("Переместить в Корзину…",systemImage:"trash",role:.destructive){m.remove(c,trash:true)}}
    }
}

struct SourceLinks:View {
    let card:Card
    @EnvironmentObject var m:Studio
    var current:Card {m.items.first{$0.key==card.key} ?? card}
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Button("Исходники · "+current.sourceCount,systemImage:"folder.badge.gearshape"){
                    m.openSources(current)
                }.buttonStyle(.plain).foregroundStyle(m.brand)
                Spacer()
                if current.sources.isEmpty {
                    Text("Создать папку в Finder").foregroundStyle(.secondary).font(.caption)
                }
            }
            if !current.sources.isEmpty {
                DisclosureGroup("Файлы и папки") {
                    ForEach(current.sources,id:\.self){url in
                        Button{m.showSource(url)}label:{
                            Label(url.lastPathComponent,systemImage:url.exists ? (url.isDirectory ? "folder":"doc"):"exclamationmark.triangle")
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                        }.buttonStyle(.plain).help(url.path).disabled(!url.exists)
                    }
                }.font(.caption)
            }
        }
    }
}

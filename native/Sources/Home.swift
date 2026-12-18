import SwiftUI
import AppKit

private let ink=Color(0x1c1d27), muted=Color(0x707485), line=Color(0xe6e6ed), paper=Color(0xf6f6f9)
extension Studio {
    var brand:Color {project.id=="iskra" ? Color(0xd5552c):Color(0x6849de)}
    func art(_ path:String)->NSImage? {
        let u=db.root.appendingPathComponent(path)
        if let img=ArtCache.images.object(forKey:u.path as NSString){return img}
        guard let img=NSImage(contentsOf:u) else{return nil}
        ArtCache.images.setObject(img,forKey:u.path as NSString);return img
    }
}
@MainActor enum ArtCache {static let images=NSCache<NSString,NSImage>()}

struct Home:View {
    @EnvironmentObject var m:Studio
    @FocusState private var focus:Bool
    var body:some View {
        HStack(spacing:0){
            Rail()
            Rectangle().fill(line).frame(width:1)
            VStack(spacing:0) {
                if !m.fault.isEmpty {failure}
                else if m.projects.isEmpty {
                    ContentUnavailableView {
                        Label("Первый проект",systemImage:"square.stack.3d.up")
                    } description: {
                        Text("Добавь проект, чтобы собирать ролики, карусели и исходники на одной доске.")
                    } actions: {
                        Button("Создать проект"){m.panel = .newProject}.buttonStyle(.borderedProminent)
                    }
                }
                else {
                    header
                    Group {
                        switch m.page {
                        case .board:Board()
                        case .library:Gallery()
                        case .stats:StatsPage()
                        case .research:Resources()
                        case .trends:TrendsPage()
                        }
                    }.id(m.project.id+m.page.rawValue)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(.horizontal,24).padding(.bottom,15)
        }.frame(minWidth:1010,minHeight:640)
        .foregroundStyle(ink).background(paper.ignoresSafeArea()).preferredColorScheme(.light).tint(m.brand)
        .overlay(alignment:.bottom) {
            if !m.notice.isEmpty {Text(m.notice).font(.system(size:13,weight:.medium)).foregroundStyle(.white).padding(.horizontal,18).padding(.vertical,11).background(ink,in:Capsule()).shadow(color:.black.opacity(0.1),radius:10).padding(.bottom,22).allowsHitTesting(false)}
        }
        .sheet(item:$m.panel){type in
            Group {switch type {case .editor(let c):Editor(c:c);case .newProject:NewProject()}}
              .environmentObject(m).preferredColorScheme(.light).tint(m.brand)
        }
    }
    var failure:some View {
        ContentUnavailableView {
            Label("Не удалось открыть каталог",systemImage:"exclamationmark.triangle")
        } description: {Text(m.fault)} actions: {
            Button("Повторить"){m.start()}
            Button("Выбрать папку проекта…"){
                if let u=Location.chooseFolder("Корневая папка библиотеки «Контент»") {
                    UserDefaults.standard.set(u.path,forKey:"Root");m.db=Library(root:u);m.start()
                }
            }
        }
    }
    var header:some View {
        HStack(spacing:11){
            Text(m.page.rawValue).font(.system(size:29,weight:.bold)).tracking(-0.9)
            Spacer(minLength:6)
            if m.page != .research {
                HStack(spacing:7){
                    Image(systemName:"magnifyingglass").foregroundStyle(muted)
                    TextField("Поиск",text:$m.query).focused($focus).textFieldStyle(.plain)
                    if !m.query.isEmpty {Button{m.query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                    else {Button("⌘F"){focus=true}.buttonStyle(.plain).foregroundStyle(muted).keyboardShortcut("f").font(.caption)}
                }.padding(.horizontal,11).frame(minWidth:80,maxWidth:206).frame(height:35).surface(.white,10,edge:line)
                if m.page != .trends {filters}
            }
            if m.page != .trends {Menu{
                Button("Добавить ролики…"){m.pick(false)}
                Button("Собрать карусель…"){m.pick(true)}
            } label:{Image(systemName:"square.and.arrow.down").frame(width:34,height:34)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(ink).frame(width:35,height:35).surface(.white,10,edge:line).help("Импорт")}
            Button{m.panel = .editor(nil)}label:{
                Label("Идея",systemImage:"plus").font(.system(size:14,weight:.semibold)).foregroundStyle(.white)
                    .padding(.horizontal,15).frame(height:35).background(m.brand,in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(.plain)
        }.frame(height:79)
    }
    var filters:some View {
        let chosen=m.pipeline+m.kind
        return Menu {
            Button("Все форматы"){m.pipeline="";m.kind=""}
            Divider()
            Section("Тип файла") {
                ForEach(Kind.allCases.filter{k in m.live.contains{$0.kind==k}},id:\.rawValue){k in
                    Button{m.kind=k.rawValue;m.pipeline=""}label:{Label(k.rawValue,systemImage:k.icon)}
                }
            }
            Section("Формат") {
                ForEach(Array(Set(m.live.map(\.pipeline))).filter{!$0.isEmpty}.sorted(),id:\.self){val in
                    Button(val){m.kind="";m.pipeline=val}
                }
            }
        } label:{
            HStack(spacing:7){Image(systemName:"slider.horizontal.3");Text(chosen.isEmpty ? "Все форматы":chosen).font(.system(size:13,weight:.medium)).lineLimit(1)}
                .padding(.horizontal,12).frame(height:35).foregroundStyle(chosen.isEmpty ? ink:m.brand)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(chosen.isEmpty ? ink:m.brand).padding(.horizontal,11).frame(height:35).surface(.white,10,edge:line)
    }
}
struct Rail:View {
    @EnvironmentObject var m:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                if let icon=m.art("native/Art/Studio.png") ?? NSApp.applicationIconImage {Image(nsImage:icon).resizable().frame(width:36,height:36)}
                Text("Контент").font(.system(size:21,weight:.bold)).tracking(-0.6)
            }.padding(.leading,4).frame(height:79)
            HStack {
                Text("ПРОЕКТЫ").font(.system(size:10.5,weight:.semibold)).tracking(1).foregroundStyle(muted)
                Spacer()
                Button{m.panel = .newProject}label:{Image(systemName:"plus").frame(width:23,height:23)}.buttonStyle(.plain).help("Добавить проект или вернуть вкладку")
            }.padding(.leading,11).padding(.trailing,5).padding(.bottom,6)
            ScrollView(.vertical,showsIndicators:false) {
                VStack(spacing:5) {
                    ForEach(m.active){p in
                        Button{m.select(p)}label:{
                            HStack(spacing:10){
                                if let img=m.art(p.moon ? "studio/web/moony-icon-32.png":"native/Art/journal/brand-icon.webp"),["moonia","iskra"].contains(p.id) {
                                    Image(nsImage:img).resizable().frame(width:25,height:25).clipShape(RoundedRectangle(cornerRadius:7))
                                }else{Image(systemName:"square.stack").frame(width:25,height:25)}
                                Text(p.name).lineLimit(1).font(.system(size:14,weight:.semibold))
                                Spacer(minLength:2)
                                if m.project.id==p.id{Image(systemName:"checkmark").font(.system(size:12,weight:.bold)).foregroundStyle(m.brand)}
                            }.padding(.horizontal,10).frame(height:41).contentShape(Rectangle())
                            .background(m.project.id==p.id ? paper:.clear,in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).contextMenu {Button("Скрыть вкладку"){m.hide(p)}.disabled(m.active.count<2)}
                    }
                }
            }.frame(height:min(175,CGFloat(m.active.count)*46))
            if !m.projects.isEmpty {
            Divider().padding(.vertical,17).padding(.horizontal,8)
            ForEach(Page.allCases,id:\.self) {p in
                item(p.rawValue,p.icon,on:m.page==p && m.stage != "archive" && m.stage != "removed"){m.show(p)}
            }
            Spacer()
            item("Архив","archivebox",on:m.stage=="archive"){m.show(.library);m.stage="archive"}
            item("Удалённые","trash",on:m.stage=="removed"){m.show(.library);m.stage="removed"}
            Divider().padding(.vertical,12).padding(.horizontal,8)
            item("В Finder","folder"){m.readyFolder()}
            } else {Spacer()}
        }.padding(.horizontal,13).padding(.bottom,15).frame(width:190).background(Color.white.ignoresSafeArea())
    }
    func item(_ name:String,_ icon:String,on:Bool=false,action:@escaping ()->Void)->some View {
        Button(action:action){
            HStack(spacing:11){
                Image(systemName:icon).font(.system(size:15,weight:.medium)).frame(width:21)
                Text(name).font(.system(size:13.5,weight:on ? .semibold:.medium))
                Spacer()
            }.foregroundStyle(on ? m.brand:Color(0x5c6071)).padding(.horizontal,11).frame(height:38)
             .background(on ? m.brand.opacity(0.09):.clear,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.vertical,1)
    }
}
struct Board:View {
    @EnvironmentObject var m:Studio
    var body:some View {
        let all=m.shown
        GeometryReader { g in
            let w=g.size.width-38
            let left=w*(m.project.id=="iskra" && all.allSatisfy{$0.stage != .plan} ? 0.222:0.266)
            let right=w*0.267
            HStack(alignment:.top,spacing:19) {
                ForEach(Stage.board,id:\.rawValue){s in
                    Lane(stage:s,items:all.filter{$0.stage==s})
                        .frame(width:s == .plan ? left:s == .published ? right:w-left-right)
                }
            }.frame(width:g.size.width,height:g.size.height,alignment:.top)
        }
    }
}
struct Lane:View {
    let stage:Stage
    let items:[Card]
    @EnvironmentObject var m:Studio
    @State private var targeted=false
    var color:Color {stage == .plan ? Color(0xf0a844):stage == .ready ? Color(0x2bb88b):Color(0x7a76ef)}
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Circle().fill(color).frame(width:8,height:8)
                Text(stage.name).font(.system(size:16,weight:.semibold)).tracking(-0.3)
                Text(String(items.count)).font(.system(size:13,weight:.medium)).foregroundStyle(muted)
                Spacer(minLength:0)
                if stage != .published {
                    Button{if stage == .plan {m.panel = .editor(nil)}else{m.pick(false)}}label:{
                        Image(systemName:"plus").foregroundStyle(muted).frame(width:22,height:24).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(stage == .plan ? "Новая идея":"Импорт")
                }
            }.frame(height:31).padding(.bottom,10).padding(.horizontal,3)
            ScrollView {
                if items.isEmpty {
                    VStack(spacing:10){
                        if stage == .plan && m.project.id=="iskra",let mug=m.art("native/Art/journal/mug.webp"){
                            Image(nsImage:mug).resizable().scaledToFit().frame(height:85)
                        } else {Image(systemName:stage.icon).font(.title).foregroundStyle(muted)}
                        Text(m.query.isEmpty && m.kind.isEmpty && m.pipeline.isEmpty ? (stage == .plan ? "Новая идея":stage == .ready ? "Добавить ролики":"Перетащи сюда публикацию"):"Ничего не найдено")
                            .foregroundStyle(muted).font(.system(size:13,weight:.medium))
                    }.frame(maxWidth:.infinity,minHeight:173)
                    .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(Color.gray.opacity(0.3),style:StrokeStyle(lineWidth:1,dash:[5])))
                    .contentShape(Rectangle()).onTapGesture{if stage == .plan {m.panel = .editor(nil)} else if stage == .ready {m.pick(false)}}
                }
                LazyVGrid(columns: stage == .ready ? [GridItem(.adaptive(minimum:173,maximum:295),spacing:13,alignment:.top)]:[GridItem(.flexible())],alignment:.leading,spacing:13){
                    ForEach(items) { c in
                        Tile(c:c).draggable("content-studio:"+c.key).modifier(InsertTarget(card:c))
                    }
                }.padding(.bottom,18)
            }.scrollIndicators(.hidden)
        }.frame(maxHeight:.infinity,alignment:.top)
        .contentShape(Rectangle())
        .background(targeted ? color.opacity(0.09):.clear,in:RoundedRectangle(cornerRadius:13))
        .dropDestination(for:String.self){s,_ in m.receive(s.first ?? "",stage,nil)} isTargeted:{targeted=$0}
    }
}
struct InsertTarget:ViewModifier {
    let card:Card
    @EnvironmentObject var m:Studio
    @State private var targeted=false
    func body(content:Content)->some View {
        content.overlay(alignment:.top) {
            if targeted {Capsule().fill(m.brand).frame(height:3).offset(y:-5)}
        }.dropDestination(for:String.self){xs,_ in m.receive(xs.first ?? "",card.stage,card.id)} isTargeted:{targeted=$0}
    }
}
struct Gallery:View {
    @EnvironmentObject var m:Studio
    var sharedFolders:some View {
        HStack(spacing:12) {
            Button("Исходники",systemImage:"folder"){m.openFolder(m.db.sources(m.project))}
                .help("Общие исходники проекта")
            Button("Референсы",systemImage:"photo.on.rectangle.angled"){m.openFolder(m.db.references(m.project))}
                .help("Референсы проекта")
        }.font(.system(size:12,weight:.medium)).foregroundStyle(m.brand).buttonStyle(.plain).fixedSize()
    }
    var body:some View {
        let list=m.shown
        VStack(spacing:17) {
            HStack {
                ForEach(["","plan","ready","published","archive","removed"],id:\.self){k in
                    Button{m.stage=k}label:{
                        Text(k.isEmpty ? "Все":Stage(rawValue:k)?.name ?? "Удалённые").font(.system(size:12,weight:.medium)).padding(.horizontal,11).frame(height:28)
                            .foregroundStyle(k==m.stage ? .white:muted).background(k==m.stage ? ink:Color.white,in:Capsule())
                    }.buttonStyle(.plain)
                }
                Spacer()
                ViewThatFits(in:.horizontal) {
                    sharedFolders.labelStyle(.titleAndIcon)
                    sharedFolders.labelStyle(.iconOnly)
                }
                Text("Найдено · "+String(list.count)).foregroundStyle(muted)
            }
            if list.isEmpty {ContentUnavailableView(m.query.isEmpty && m.kind.isEmpty && m.pipeline.isEmpty ? "Здесь пока пусто":"Ничего не найдено",systemImage:"tray")}
            else {
                ScrollView{
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:201,maximum:285),spacing:15,alignment:.top)],spacing:15) {
                        ForEach(list){c in Tile(c:c,grid:true)}
                    }
                }.id(m.stage)
            }
        }
    }
}

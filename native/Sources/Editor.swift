import SwiftUI
import AppKit
struct Editor:View {
    let c:Card?
    @State var data:[String:String]
    @State var attach=""
    @State var message=""
    @State var copyNote=false
    @State var openMetrics:Bool
    @EnvironmentObject var m:Studio
    var hasMedia:Bool {!(c?.files.isEmpty ?? true)}
    static let names=["title","pipeline","category","status","description","notes","caption","link","publishedAt"]
    init(c:Card?){
        self.c=c
        var values=[String:String]()
        for k in Self.names {values[k]=c?.raw.str(k) ?? ""}
        for (k,_,_) in metrics {values[k]=c?.raw.int(k).map(String.init) ?? ""}
        values["status"]=c?.stage.rawValue ?? "plan"
        _openMetrics=State(initialValue:c?.stage == .published)
        _data=State(initialValue:values)
    }
    func field(_ key:String)->Binding<String>{
        Binding(get:{data[key] ?? ""},set:{data[key]=$0})
    }
    @ViewBuilder func input(_ key:String,_ label:String,_ prompt:String="")->some View {
        VStack(alignment:.leading,spacing:5){
            Text(label).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
            TextField(prompt,text:field(key)).textFieldStyle(.roundedBorder)
        }
    }
    @ViewBuilder func multi(_ key:String,_ label:String,_ height:CGFloat)->some View{
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(label).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                Spacer()
                if key=="caption" {
                    Button(copyNote ? "Скопировано":"Копировать",systemImage:copyNote ? "checkmark":"doc.on.doc"){
                        m.copy(data[key] ?? "");copyNote=true
                        DispatchQueue.main.asyncAfter(deadline:.now()+1.5){copyNote=false}
                    }.buttonStyle(.plain).foregroundStyle(m.brand).disabled((data[key] ?? "").isEmpty)
                }
            }
            TextEditor(text:field(key)).font(.system(size:14)).scrollContentBackground(.hidden).padding(7)
                .frame(height:height).surface(.white,8,edge:.black.opacity(0.13))
        }
    }
    var form:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                input("title","Название","О чём публикация?")
                if c != nil {
                    Picker("Статус",selection:field("status")) {
                        ForEach(Stage.allCases,id:\.rawValue){s in Text(s.name).tag(s.rawValue)}
                    }.labelsHidden().pickerStyle(.segmented).onChange(of:data["status"]){_,s in if s=="published"{openMetrics=true}}
                }
                HStack{
                    input("pipeline","Формат","Например, карусель")
                    input("category","Тема или площадка","Например, Telegram")
                }
                if c?.files.isEmpty ?? true {multi("description","Идея",99)}
                if let card=c,card.files.isEmpty{
                    let free=m.live.filter{$0.source=="auto" && (!m.project.moon || $0.first?.pathExtension.lowercased()=="mp4")}
                    if !free.isEmpty {
                        Picker("Привязать файл",selection:$attach) {
                            Text("Из папки «Готово»").tag("")
                            ForEach(free){candidate in Text(candidate.title).tag(candidate.id)}
                        }
                    }
                }
                multi("caption","Подпись",124)
                if c != nil {
                    DisclosureGroup("Публикация и статистика",isExpanded:$openMetrics) {
                        VStack(alignment:.leading,spacing:9) {
                            HStack(alignment:.bottom) {
                                input("link","Ссылка","https://…")
                                if let url=publicLink(data["link"] ?? ""){Button{NSWorkspace.shared.open(url)}label:{Image(systemName:"arrow.up.right.square")}}
                            }
                            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3)) {
                                input("publishedAt","Дата","ГГГГ-ММ-ДД")
                                ForEach(metrics,id:\.0){k,label,_ in input(k,label,"—")}
                            }
                        }.padding(.vertical,5)
                    }
                }
                if c?.files.isEmpty == false {multi("description","Описание",66)}
                multi("notes","Заметки",75)
                if let c {
                    SourceLinks(card:c)
                }
                if let c,!c.files.isEmpty {Text(c.files[0].path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)}
            }.padding(.horizontal,3).padding(.bottom,4)
        }
    }
    var body:some View {
        HStack(spacing:20) {
            if let c,hasMedia {Viewer(c:c).frame(minWidth:335,maxWidth:.infinity)}
            VStack(alignment:.leading,spacing:14){
                HStack {
                    Text(c==nil ? "Новая идея":c!.removed ? "Удалённая карточка":"Карточка публикации").font(.system(size:20,weight:.bold))
                    Spacer()
                    Text(m.project.name).fontWeight(.medium).foregroundStyle(m.brand)
                }
                form
                if !message.isEmpty {Text(message).foregroundStyle(Color.orange).lineLimit(3)}
                HStack {
                    if let c {
                        if c.removed {
                            Button("Восстановить"){m.remove(c)}
                        } else {
                            Menu {
                                Button("Убрать из библиотеки",systemImage:"minus.circle"){m.remove(c)}
                                if !c.files.isEmpty {Button("Переместить в Корзину…",systemImage:"trash",role:.destructive){m.remove(c,trash:true)}}
                            } label:{Image(systemName:"trash")}.fixedSize().help("Удаление")
                        }
                        if !c.files.isEmpty {
                            Button{m.reveal(c.files)}label:{Image(systemName:"folder")}.help("Показать все файлы в Finder")
                        }
                    }
                    Spacer()
                    Button("Отмена"){m.panel=nil}.keyboardShortcut(.cancelAction)
                    Button(c==nil ? "Добавить":"Сохранить"){save()}.buttonStyle(.borderedProminent).keyboardShortcut("s")
                }.controlSize(.large)
            }.frame(width:hasMedia ? 432:520)
        }.padding(21).frame(width:hasMedia ? min(940,(NSScreen.main?.visibleFrame.width ?? 1160)-92):564,height:min(708,(NSScreen.main?.visibleFrame.height ?? 875)-100))
          .background(Color(0xf7f7f9))
          .onAppear{if c==nil {data["pipeline"]=m.pipeline.isEmpty ? (m.project.moon ? "Интерактив":"Ролик"):m.pipeline}}
    }
    func save() {
        var values=Row()
        for k in Self.names {
            let v=(data[k] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if k=="title" && v.isEmpty{message="Добавь название.";return}
            if k=="link" && !v.isEmpty && publicLink(v)==nil{message="Проверь ссылку на публикацию.";return}
            if k=="publishedAt" && !v.isEmpty && v != c?.raw.str(k) {
                let f=DateFormatter();f.dateFormat="yyyy-MM-dd";f.isLenient=false
                guard let d=f.date(from:v),f.string(from:d)==v else {message="Укажи дату в формате ГГГГ-ММ-ДД.";return}
            }
            if v != (c?.raw.str(k) ?? "") {if k=="publishedAt" && v.isEmpty {values[k]=NSNull()}else{values[k]=v}}
        }
        for (k,field,_) in metrics{
            let v=(data[k] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if v.isEmpty {if c?.raw.int(k) != nil {values[k]=NSNull()};continue}
            guard let n=Int(v),n>=0,n<9007199254740992 else {message=field+" — нужно целое неотрицательное число.";return}
            if n != c?.raw.int(k){values[k]=n}
        }
        do {
            m.items=try m.db.save(m.project,id:c?.id,fields:values,attach:attach.isEmpty ? nil:attach)
            if c==nil {m.show(.board)}
            m.panel=nil;m.say("Сохранено")
        } catch {message=error.localizedDescription}
    }
}

struct NewProject:View {
    @EnvironmentObject var m:Studio
    @State var name=""
    @State var dir:URL?
    @State var message=""
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Новый проект").font(.title2.bold())
            TextField("Название",text:$name).textFieldStyle(.roundedBorder)
            Text("Можешь подключить папку с готовыми роликами. Если пропустишь этот шаг, папка появится в библиотеке.").foregroundStyle(Color.dim)
            Button("Выбрать папку…",systemImage:"folder"){
                if let url=Location.chooseFolder("Отдельная папка для готовых файлов проекта"){
                    dir=url
                    if name.isEmpty {name=url.lastPathComponent=="Готово" ? url.deletingLastPathComponent().lastPathComponent:url.lastPathComponent}
                }
            }
            if let dir {Text(dir.path).foregroundStyle(.secondary)}
            if !m.hidden.isEmpty {
                Divider();Text("Вернуть скрытую вкладку")
                ForEach(m.projects.filter{m.hidden.contains($0.id)}){p in Button(p.name){m.restore(p);m.panel=nil}}
            }
            if !message.isEmpty {Text(message).foregroundStyle(Color.orange)}
            HStack{
                Spacer();Button("Отмена"){m.panel=nil}.keyboardShortcut(.cancelAction)
                Button("Добавить"){
                    do {let p=try m.db.register(name,folder:dir)
                        m.projects=try m.db.projects();m.select(p);m.show(.board);m.panel=nil
                    } catch {message=error.localizedDescription}
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.controlSize(.large).padding(24).frame(width:462).background(Color(0xf7f7f9))
    }
}

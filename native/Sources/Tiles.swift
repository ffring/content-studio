import SwiftUI

struct Tile:View {
    let c:Card
    var grid=false
    @EnvironmentObject var m:Studio
    @State private var hover=false
    @State private var thumb=Cover()
    var idea:Bool {c.stage == .plan && c.files.isEmpty}
    var illustrated:Bool {c.kind != .idea}
    var flavor:String { c.stage == .published && !c.raw.str("publishedAt").isEmpty ? c.raw.str("publishedAt").prefix(10).split(separator:"-").reversed().joined(separator:"."):c.pipeline }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if illustrated {picture}
            VStack(alignment:.leading,spacing:8) {
                if idea {
                    HStack {
                        if let img=ideaImage {
                            Image(nsImage:img).resizable().scaledToFit().frame(width:39,height:39)
                        }else{Image(systemName:"lightbulb").foregroundStyle(m.brand)}
                        Text(c.category.isEmpty ? c.pipeline:c.category).foregroundStyle(m.brand).font(.system(size:12,weight:.medium))
                        Spacer()
                        ReferenceLink(c:c)
                        dots
                    }
                }
                if !illustrated && !idea {
                    HStack {
                        Image(systemName:c.kind.icon).foregroundStyle(m.brand)
                        Text(c.category.isEmpty ? c.pipeline:c.category).font(.caption).foregroundStyle(Color.dim).lineLimit(1)
                        Spacer()
                        dots
                    }
                }
                Text(c.title).font(.system(size:15,weight:.semibold)).tracking(-0.25)
                    .minimumScaleFactor(0.9).lineLimit(illustrated && c.project != "iskra" ? 2:3,reservesSpace:illustrated && c.project != "iskra" && (c.stage != .published || grid)).fixedSize(horizontal:false,vertical:true)
                if !illustrated && !c.teaser.isEmpty {
                    Text(c.teaser).font(.system(size:13)).lineSpacing(2).foregroundStyle(Color(0x747785)).lineLimit(idea ? 2:4).fixedSize(horizontal:false,vertical:true)
                }
                if !idea || c.removed {footer}
            }.padding(.horizontal,14).padding(.top,illustrated ? 11:13).padding(.bottom,13)
        }
        .frame(maxWidth:.infinity,alignment:.leading).background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius:15,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(hover ? m.brand.opacity(0.6):Color.black.opacity(0.044),lineWidth:1).allowsHitTesting(false))
        .shadow(color:Color.black.opacity(hover ? 0.08:0.025),radius:hover ? 6:2,y:2)
        .contentShape(Rectangle()).onHover{hover=$0}
        .onTapGesture{m.panel = .editor(c)}.contextMenu{CardActions(c:c)}
        .accessibilityElement(children:.contain).accessibilityLabel(c.title)
        .task(id:c.key+String(c.stamp)){
            if illustrated {
                let v=await ThumbPool.shared.make(c)
                if !Task.isCancelled{thumb=v}
            }
        }
    }
    var ideaImage:NSImage? {
        let map=["idea-1":"planet","idea-2":"star","idea-3":"headphones","idea-4":"crystal","idea-5":"heart","idea-6":"rings","story-1":"moon","story-2":"heart"]
        return map[c.id].flatMap{m.art("studio/web/v3-obj-"+$0+".webp")}
    }
    var footer:some View {
        HStack(spacing:10){
            if c.removed {
                Button("Восстановить",systemImage:"arrow.uturn.backward"){m.remove(c)}
            } else {
                Text(flavor).foregroundStyle(Color.dim).font(.system(size:11.5,weight:.medium)).minimumScaleFactor(0.75).lineLimit(1)
                Spacer(minLength:0)
                if !c.caption.isEmpty {Button{m.copy(c.caption)}label:{Image(systemName:"doc.on.doc")}.help("Копировать текст")}
                if !c.files.isEmpty {Button{m.reveal(c.files)}label:{Image(systemName:"folder")}.help("Показать в Finder")}
                if let url=publicLink(c.link) {Button{NSWorkspace.shared.open(url)}label:{Image(systemName:"arrow.up.right")}.help("Перейти к публикации")}
            }
        }.buttonStyle(.plain).font(.system(size:13,weight:.medium)).foregroundStyle(Color(0x707485)).frame(height:18)
    }
    var dots:some View {
        Menu {CardActions(c:c)}label:{
            Image(systemName:"ellipsis").font(.system(size:14,weight:.semibold)).frame(width:23,height:20).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Действия с карточкой")
    }
    var badge:String {
        if let n=thumb.seconds{return String(format:"%d:%02d",n/60,n%60)}
        if c.files.count>1 {return String(c.files.count)}
        return c.kind == .video ? "":c.pipeline
    }
    var picture:some View {
        Color.clear.aspectRatio(1.25,contentMode:.fit)
        .overlay {
            GeometryReader { g in
                let size=g.size
                ZStack {
                    Color(0xe2e3eb)
                    if let art=artwork {
                        ZStack {
                            LinearGradient(colors:art.1,startPoint:.top,endPoint:.bottom)
                            if art.2 {
                                ForEach(0..<3,id:\.self){i in
                                    if let card=m.art("production/assets/major-"+["18","08","17"][i]+".webp"){
                                        Image(nsImage:card).resizable().scaledToFit().frame(height:size.height*0.84)
                                            .rotationEffect(.degrees(Double(i-1)*10)).offset(x:CGFloat(i-1)*size.width*0.217,y:i==1 ? 0:size.height*0.07)
                                    }
                                }
                            }else{
                                Image(nsImage:art.0).resizable().scaledToFit().frame(height:size.height*0.94)
                            }
                        }
                    } else if let img=thumb.image {
                        let isStory=c.pipeline=="История из жизни"
                        let isTall=img.size.height>img.size.width
                        let h=size.width*img.size.height/max(1,img.size.width)
                        Image(nsImage:img).resizable().scaledToFill()
                            .frame(width:size.width,height:size.height,alignment:isTall ? .top:.center)
                            .offset(y:isTall ? -(h-size.height)*(isStory ? 0.05:0.27):0)
                    }
                }.frame(width:size.width,height:size.height).clipped()
            }
        }
        .overlay(alignment:.topTrailing){dots.tint(.white).foregroundStyle(Color.white).frame(width:25,height:25).background(.black.opacity(0.44),in:Circle()).padding(9)}
        .overlay(alignment:.bottomTrailing){
            Button{m.openSources(c)}label:{
                HStack(spacing:4) {
                    Image(systemName:"folder.badge.gearshape").font(.system(size:11))
                    Text(c.sourceCount).font(.system(size:11,weight:.semibold)).monospacedDigit()
                }.padding(.vertical,5).padding(.horizontal,8).foregroundStyle(.white).background(.black.opacity(0.62),in:Capsule())
            }.buttonStyle(.plain).padding(9).help(c.sources.isEmpty ? "Создать папку «Исходники»":"Исходники в Finder")
                .accessibilityLabel("Исходники · "+c.sourceCount)
        }
        .overlay(alignment:.bottomLeading){
            HStack(spacing:4){ Image(systemName:c.kind.icon).font(.system(size:9))
                if !badge.isEmpty{Text(badge).font(.system(size:11,weight:.semibold)).monospacedDigit()}
            }.padding(.vertical,5).padding(.horizontal,8).foregroundStyle(.white).background(.black.opacity(0.62),in:Capsule()).padding(9)
        }
    }
    var artwork:(NSImage,[Color],Bool)? {
        guard c.project=="moonia",let file=c.first?.lastPathComponent else{return nil}
        let values:[String:(String,Int,Int)]=["01":("selena-compatibility",0x392c73,0xd28ecc),"02":("selena-tarot",0x221943,0x8073c1),"03":("selena-forecast",0x152555,0x899de8),"04":("selena-matrix",0x543171,0xef998e),"05":("selena-meditations",0x141739,0x7976bb)]
        let k=String(file.prefix(2))
        guard file.contains(" — "),let v=values[k],let img=m.art("native/Art/moon/"+v.0+".webp") else{return nil}
        return (img,[Color(v.1),Color(v.2)],k=="02")
    }
}

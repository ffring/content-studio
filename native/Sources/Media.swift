import AppKit
import SwiftUI
import AVKit
import ImageIO

extension Color {
    init(_ rgb:Int) {self.init(red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255)}
    static let dim=Color(0x6f7382)
    static let panelFill=Color(0xffffff)
    static let lilac=Color(0xbca4ff)
}
extension Project {
    var hue:Color { switch id {case "moonia":.lilac;case "iskra":Color(0xdb4d22);default:Color(0x78d9d3)} }
}
extension Stage {
    var color:Color {switch self {case .plan:.lilac;case .ready:Color(0x67dfca);case .published:Color(0x85baff);case .archive:.dim}}
}
extension View {
    func surface(_ color:Color, _ radius:CGFloat=12,edge:Color=Color.white.opacity(0.075)) -> some View {
        background(RoundedRectangle(cornerRadius:radius,style:.continuous).fill(color))
            .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(edge,lineWidth:1).allowsHitTesting(false))
    }
}
struct Cover {
    var image:NSImage?
    var seconds:Int?
}
actor ThumbPool {
    static let shared=ThumbPool()
    final class Box:NSObject {let value:Cover;init(_ c:Cover){value=c}}
    private let cache=NSCache<NSString,Box>()
    init(){cache.countLimit=220}
    func make(_ c:Card) async ->Cover {
        let key=(c.key+"|"+String(c.stamp)+"|"+String(c.poster)) as NSString
        if let cached=cache.object(forKey:key){return cached.value}
        var cover=Cover()
        guard let url=c.first, !Task.isCancelled else {return cover}
        if c.kind == .video {
            let asset=AVURLAsset(url:url)
            let seconds=(try? await asset.load(.duration).seconds) ?? 0
            if seconds.isFinite && seconds>0 {cover.seconds=Int(seconds.rounded())}
            let gen=AVAssetImageGenerator(asset:asset)
            gen.maximumSize=CGSize(width:520,height:570)
            gen.appliesPreferredTrackTransform=true
            gen.requestedTimeToleranceBefore=CMTime(seconds:0.15,preferredTimescale:600)
            gen.requestedTimeToleranceAfter=gen.requestedTimeToleranceBefore
            let t=CMTime(seconds:max(0,min(c.poster,seconds-0.08)),preferredTimescale:600)
            var frame=try? await gen.image(at:t).image
            if frame==nil {frame=try? await gen.image(at:.zero).image}
            if let cg=frame {
                cover.image=NSImage(cgImage:cg,size:.zero)
            }
        } else if c.kind == .carousel {
            let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:570,kCGImageSourceCreateThumbnailWithTransform:true]
            if let src=CGImageSourceCreateWithURL(url as CFURL,nil),let img=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) {
                cover.image=NSImage(cgImage:img,size:.zero)
            }
        }
        if cover.image != nil || cover.seconds != nil {cache.setObject(Box(cover),forKey:key)}
        return cover
    }
}
struct Player:NSViewRepresentable {
    var url:URL
    func makeNSView(context:Context)->AVPlayerView {
        let view=AVPlayerView()
        view.controlsStyle = .floating;view.showsFullScreenToggleButton=true
        view.player=AVPlayer(url:url);view.player?.play()
        return view
    }
    func updateNSView(_ view:AVPlayerView,context:Context) {}
    static func dismantleNSView(_ view:AVPlayerView,coordinator:()) {view.player?.pause();view.player=nil}
}
struct MovieCover:View {
    var c:Card
    let url:URL
    @State private var playing=false
    @State private var cover=Cover()
    var body:some View {
        if playing { Player(url:url) }
        else {
            Button{playing=true}label:{
                ZStack {
                    Color.black
                    if let image=cover.image {
                        Image(nsImage:image).resizable().scaledToFit()
                    }
                    Image(systemName:"play.fill").foregroundStyle(Color.white).font(.system(size:25,weight:.bold))
                        .padding(.leading,4).frame(width:68,height:68)
                        .background(.black.opacity(0.62),in:Circle()).overlay(Circle().stroke(.white.opacity(0.32),lineWidth:1))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Воспроизвести").task {cover=await ThumbPool.shared.make(c)}
        }
    }
}
struct Viewer:View {
    let c:Card
    @EnvironmentObject var model:Studio
    @State private var n=0
    var body:some View {
        let url=c.files[n]
        VStack(spacing:9) {
            Group {
                if !url.exists {
                    ContentUnavailableView("Файл не найден",systemImage:"folder.badge.questionmark",description:Text(url.path))
                }else if c.kind == .video {
                    MovieCover(c:c,url:url)
                }else if let img=NSImage(contentsOf:url) {
                    Image(nsImage:img).resizable().scaledToFit()
                } else {
                    ContentUnavailableView("Слайд не открылся",systemImage:"photo",description:Text(url.lastPathComponent))
                }
            }.id(url).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black.opacity(0.5),in:RoundedRectangle(cornerRadius:10)).clipped()
            if c.files.count>1 {
                HStack(spacing:18) {
                    Button{n-=1}label:{Image(systemName:"chevron.left")}.disabled(n==0).keyboardShortcut(.leftArrow,modifiers:[])
                    Text(String(n+1)+" / "+String(c.files.count)).monospacedDigit()
                    Button{n+=1}label:{Image(systemName:"chevron.right")}.disabled(n+1>=c.files.count).keyboardShortcut(.rightArrow,modifiers:[])
                }
            }
            HStack {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(url.path)
                Spacer()
                Button("В Finder",systemImage:"folder"){model.reveal([url])}
            }
        }
    }
}

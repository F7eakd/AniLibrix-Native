import Foundation
import AVFoundation
@main struct Verify{
 static func main() async throws {
 for path in CommandLine.arguments.dropFirst(){
 let a=AVURLAsset(url:URL(fileURLWithPath:path))
 let duration=try await a.load(.duration).seconds
 let video=try await a.loadTracks(withMediaType:.video)
 let audio=try await a.loadTracks(withMediaType:.audio)
 precondition(!video.isEmpty && !audio.isEmpty && duration>400)
 let size=try await video[0].load(.naturalSize)
 let generator=AVAssetImageGenerator(asset:a)
 generator.maximumSize=CGSize(width:120,height:90)
 for fraction in [0.1,0.5,0.9] {
 let result=try await generator.image(at:CMTime(seconds:duration*fraction,preferredTimescale:600))
 precondition(result.image.width>0)
 }
 print(a.url.lastPathComponent,duration,size,"audio and video tracks, sampled 3 frames")
 }
 }
}

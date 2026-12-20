import AVFoundation
import Foundation
@main struct Lifetime {
 @MainActor static func main() async {
 var references = [Reference]()
 for _ in 0..<50 {
 autoreleasepool {
 let player=AVPlayer()
 let item=AVPlayerItem(url:URL(fileURLWithPath:"/tmp/ani-missing.mov"))
 references.append(Reference(player:player,item:item))
 player.replaceCurrentItem(with:item)
 player.pause()
 player.replaceCurrentItem(with:nil)
 }
 }
 try? await Task.sleep(for:.seconds(2))
 print("Remaining players",references.filter{$0.player != nil}.count,"remaining items",references.filter{$0.item != nil}.count)
 }
 struct Reference {weak var player:AVPlayer?;weak var item:AVPlayerItem?}
}

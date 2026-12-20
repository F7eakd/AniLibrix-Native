import AppKit
func block(_ kind:String,_ payload:Data)->Data {
 var length=UInt32(payload.count+8).bigEndian
 return Data(kind.utf8)+Data(bytes:&length,count:4)+payload
}
var icons=Data()
for (n,kind,retina) in [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),(256,"ic08","ic14"),(512,"ic09","ic10")] {
 for (code,suffix) in [(kind,""),(retina,"@2x")] {
 let data=try Data(contentsOf:URL(fileURLWithPath:"AppIcon.iconset/icon_\(n)x\(n)\(suffix).png"))
 icons.append(block(code,data))
 }
}
let packed=block("icns",icons)
guard let image=NSImage(data:packed) else{fatalError()}
print(image.representations.map{$0.pixelsWide})
precondition(image.representations.count==10)
try packed.write(to:URL(fileURLWithPath:"AppIcon.icns"),options:.atomic)

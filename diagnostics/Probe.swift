import Foundation
@main struct Probe {
 static func main() async {
 var log = ""
 for route in ["anime/releases/latest","anime/releases/10294","anime/catalog/releases","app/search/releases"] {
 do {
 let rows = try await Service.fetch(route,query:route.contains("search") ? ["query":"Наруто"] : [:])
 log += "\(route) \(rows.count) \(rows.first?.poster?.host ?? "-") \(rows.first?.episodes.count ?? 0)\n"
 } catch {log += "\(route) \(error.localizedDescription)\n"}
 try? log.write(to:URL(fileURLWithPath:"probe.log"),atomically:true,encoding:.utf8)
 }
 }
}

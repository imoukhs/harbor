import CoreGraphics
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in l where (w["kCGWindowOwnerName"] as? String) == "Harbor" {
  let b = w["kCGWindowBounds"] as! [String: Any]; let wd = b["Width"] as! Double
  if wd > 700 && wd != 740 { print(w["kCGWindowNumber"]!); break } }

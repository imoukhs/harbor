import Foundation
DistributedNotificationCenter.default().postNotificationName(.init("local.harbor.command"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)

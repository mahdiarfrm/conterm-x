import CxCore
import Foundation
#if canImport(IOKit)
import IOKit
#endif

enum ThisMachine {
    /// As its shells call it. On a Mac it may change with the network.
    static var name: String {
        var name = [CChar](repeating: 0, count: 256)
        return gethostname(&name, name.count - 1) == 0 ? String(cString: name) : ""
    }

    /// It doesn't change while the server runs.
    static let kind: MachineKind = {
        #if canImport(IOKit)
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { IOObjectRelease(product) }
        // Virtual machines have none.
        guard product != 0, let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, nil, 0)?
            .takeRetainedValue() as? Data else { return .other }
        return MachineKind(mac: String(decoding: data.prefix { $0 != 0 }, as: UTF8.self))
        #else
        func said(_ file: String) -> String {
            ((try? String(contentsOfFile: "/sys/class/dmi/id/" + file, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return MachineKind(vendor: said("sys_vendor"), product: said("product_name"), chassis: Int(said("chassis_type")))
        #endif
    }()
}

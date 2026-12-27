import Foundation

/// What a machine is, for the symbol beside its name.
public enum MachineKind: String, Codable, Sendable, CaseIterable {
    case laptop, mini, studio, desktop, server, cloud
    /// Reached, and nothing known of it.
    case other

    public init(from decoder: any Decoder) throws {
        // A newer server may know more kinds.
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    /// From what a Mac calls its model: `Mac mini (2024)`.
    public init(mac product: String) {
        let p = product.lowercased()
        self = p.contains("macbook") ? .laptop : p.contains("mini") ? .mini : p.contains("studio") ? .studio
            : p.contains("virtual") ? .cloud : .desktop
    }

    /// From what the firmware of a PC says: its maker, its model and the number
    /// of its kind of case, as SMBIOS counts them.
    public init(vendor: String, product: String, chassis: Int?) {
        let said = (vendor + " " + product).lowercased()
        let clouds = ["amazon", "google", "digitalocean", "hetzner", "linode", "akamai", "vultr", "openstack", "alibaba", "oracle",
                      "ovh", "scaleway", "upcloud", "qemu", "kvm", "xen", "vmware", "virtual", "bochs", "parallels", "innotek"]
        if clouds.contains(where: said.contains) { self = .cloud; return }
        self = switch chassis {
        case 8, 9, 10, 14, 30, 31, 32: .laptop
        case 35, 36: .mini
        case 3, 4, 5, 6, 7, 13, 15, 16, 24: .desktop
        default: .server
        }
    }

    /// From its name alone, for one that doesn't say; nil when that tells
    /// nothing.
    public init?(name: String) {
        let n = name.lowercased()
        if n.contains("macbook") || n.contains("laptop") || n.contains("thinkpad") { self = .laptop }
        else if n.contains("mini") { self = .mini }
        else if n.contains("studio") { self = .studio }
        else if n.contains("imac") || n.contains("mac-pro") || n.contains("desktop") || n.hasSuffix("-pc") { self = .desktop }
        else { return nil }
    }
}

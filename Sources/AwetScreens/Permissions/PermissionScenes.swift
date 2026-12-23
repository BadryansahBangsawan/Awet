import AwetCore
import AwetUI
import SwiftUI

/// Pictures of the permissions, and of the tiles of Setelan that depend on them.
@MainActor
enum PermissionScenes {
    static func waiting(for permission: MacPermission) -> DemoPermissions {
        let demo = DemoPermissions(.notAsked)
        demo.unanswered = [permission]
        demo.answers = [.camera: .denied]
        return demo
    }

    private static let half: [MacPermission: PermissionState] = [.camera: .denied, .screen: .notAsked, .disk: .notAsked, .accessibility: .denied]

    static func register(in registry: RoomRegistry) {
        let scenes: [(String, ChargePhase, @MainActor () -> DemoPermissions)] = [
            ("izin", .helperMissing, { DemoPermissions(.notAsked) }),
            ("izin-separuh", .charging(to: 80), { DemoPermissions(except: half) }),
            ("izin-ditolak", .charging(to: 80), { DemoPermissions(.denied) }),
            ("izin-lengkap", .charging(to: 80), { DemoPermissions() }),
            ("izin-buka-ulang", .charging(to: 80), {
                let demo = DemoPermissions()
                demo.needsReopen = true
                return demo
            }),
        ]
        for (name, phase, permissions) in scenes {
            registry.snapshot(name, room: .settings, page: "permissions") {
                Demo.services(battery: DemoBattery(phase: phase), permissions: permissions())
            }
        }
        registry.snapshot("setelan-izin-kurang", room: .settings, page: "main") {
            Demo.services(permissions: DemoPermissions(except: [.notifications: .denied, .disk: .notAsked]))
        }
        registry.snapshot("izin-nanya", size: CGSize(width: 684, height: 524)) {
            let services = Demo.services(permissions: waiting(for: .disk))
            let model = PermissionsModel(services: services)
            return PermissionGrid(model: model, size: CGSize(width: 684, height: 524))
                .background(Color.canvas)
                .services(services)
                .task { await model.askAll() }
        }
    }
}

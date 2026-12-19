import Foundation
import ServiceManagement

// * -- Управління автозапуском застосунку при вході в систему --
enum LaunchAtLoginController {
    // * -- Реальний системний статус автозапуску --
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    static var requiresApproval: Bool {
        status == .requiresApproval
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // * -- Увімкнення або вимкнення запуску при вході з поверненням фактичного статусу --
    @discardableResult
    static func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else {
            if SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        }
        return SMAppService.mainApp.status
    }
}

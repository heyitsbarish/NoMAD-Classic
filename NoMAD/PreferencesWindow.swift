//
//  PreferencesWindow.swift
//  NoMAD
//
//  Created by Joel Rennich on 4/21/16.
//  Copyright © 2016 Trusource Labs. All rights reserved.
//

import Cocoa
import ServiceManagement

protocol PreferencesWindowDelegate {
    func doTheNeedfull()
}

class PreferencesWindow: NSWindowController, NSWindowDelegate {

    var delegate: PreferencesWindowDelegate?

    // The UI controls are connected with simple SharedDefaults bindings.
    // This means that they stay syncronized with the Defaults system and we
    // don't need to get into messing with state checking when loading the window.

    @IBOutlet weak var ADDomainTextField: NSTextField!
    @IBOutlet weak var KerberosRealmField: NSTextField!
    @IBOutlet weak var x509CAField: NSTextField!
    @IBOutlet weak var TemplateField: NSTextField!
    @IBOutlet weak var ButtonNameField: NSTextField!
    @IBOutlet weak var HotKeyField: NSTextField!
    @IBOutlet weak var CommandField: NSTextField!
    @IBOutlet weak var SecondsToRenew: NSTextField!

    // Check boxes
    @IBOutlet weak var UseKeychain: NSButton!
    @IBOutlet weak var RenewTickets: NSButton!
    @IBOutlet weak var ShowHome: NSButton!

    override var windowNibName: String? {
        return "PreferencesWindow"
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        self.window?.center()
        self.disableManagedPrefs()
        self.addOpenAtLoginCheckbox()
    }

    // MARK: Open at Login

    private var openAtLoginCheckbox: NSButton?

    /// Adds a row below the existing checkboxes. The login item is owned by
    /// macOS, not our preferences, so this isn't bound to a default like the
    /// others. SMAppService needs macOS 13.
    private func addOpenAtLoginCheckbox() {
        guard #available(macOS 13.0, *), let window = self.window, let content = window.contentView else { return }

        let rowHeight: CGFloat = 23
        // everything else is pinned to the top, so this opens a gap at the bottom
        window.setContentSize(NSSize(width: content.frame.width, height: content.frame.height + rowHeight))

        let checkbox = NSButton(checkboxWithTitle: "Open at Login", target: self, action: #selector(toggleOpenAtLogin))
        checkbox.identifier = NSUserInterfaceItemIdentifier("OpenAtLogin")
        content.layoutSubtreeIfNeeded()
        checkbox.frame = RenewTickets.frame.offsetBy(dx: 0, dy: -rowHeight)
        checkbox.autoresizingMask = [.maxXMargin, .minYMargin]
        content.addSubview(checkbox)
        openAtLoginCheckbox = checkbox
        updateOpenAtLogin()
    }

    private func updateOpenAtLogin() {
        guard #available(macOS 13.0, *) else { return }
        openAtLoginCheckbox?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @available(macOS 13.0, *)
    @objc private func toggleOpenAtLogin(_ sender: NSButton) {
        let wantsOn = sender.state == .on
        let service = SMAppService.mainApp
        do {
            if wantsOn {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            myLogger.logit(.base, message: "Unable to change Open at Login: \(error)")
        }
        // the user turned it off in System Settings, so only they can turn it back on
        if wantsOn && service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        updateOpenAtLogin()
    }

    /// It can also be changed in System Settings while we're running.
    func windowDidBecomeKey(_ notification: Notification) {
        updateOpenAtLogin()
    }

    func windowShouldClose(_ sender: Any) -> Bool {

        // Make sure we have an AD Domain. Either require the user to enter one
        // or quit.
        if ADDomainTextField.stringValue == "" {
            let alertController = NSAlert()
            alertController.messageText = "The AD Domain needs to be filled out."
            alertController.addButton(withTitle: "OK")
            alertController.addButton(withTitle: "Quit NoMAD")
            alertController.beginSheetModal(for: self.window!) { response in
                if response.rawValue == 1001 {
                    NSApp.terminate(self)
                }
            }
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        // If no Kerberos realm has been entered, assume it's the same as the AD Domain.
        if KerberosRealmField.stringValue == "" {
            defaults.set(ADDomainTextField.stringValue.uppercased(), forKey: Preferences.kerberosRealm)
        }

        // double check that we have a Kerberos Realm

        if defaults.string(forKey: Preferences.kerberosRealm) == "" || defaults.string(forKey: Preferences.kerberosRealm) == nil {
            defaults.set(defaults.string(forKey: Preferences.aDDomain)?.uppercased(), forKey: Preferences.kerberosRealm)
        }

        // update the Chrome configuration

        if defaults.bool(forKey: Preferences.configureChrome) {
            configureChrome()
        }

        NotificationCenter.default.post(updateNotification)
    }

    /// Disable the UI for managed preferences.
    ///
    /// Because of naming disparities we are cycling through the controls in
    /// the `contentView` of the window and looking at their `identifier` keys.
    /// These keys are set to the same string as the preference value they
    /// control.
    func disableManagedPrefs() {
        guard let controls = self.window?.contentView?.subviews else {
            myLogger.logit(.debug, message: "Preference window somehow drew without any controls.")
            return
        }
        //MARK: TODO This smells to be overly clever. We should find a simpler way.
        for object in controls {
            let identifier = object.identifier
            if defaults.objectIsForced(forKey: identifier!.rawValue) {
                switch object.className {
                case "NSTextField":
                    let textField = object as! NSTextField
                    textField.isEnabled = false
                case "NSButton":
                    let button = object as! NSButton
                    button.isEnabled = false
                default:
                    return
                }
            }
        }
    }

    func configureChrome() {

        // create new instance of defaults for com.google.Chrome

        let chromeDefaults = UserDefaults.init(suiteName: "com.google.Chrome")
        var chromeDomain = defaults.string(forKey: Preferences.configureChromeDomain) ?? defaults.string(forKey: Preferences.aDDomain)!

        // add the wildcard

        chromeDomain = "*" + chromeDomain

        var change = false

        // find the keys and add the domain

        let chromeAuthServer = chromeDefaults?.string(forKey: "AuthServerWhitelist")
        var chromeAuthServerArray = chromeAuthServer?.components(separatedBy: ",")

        if chromeAuthServerArray != nil {
            if !((chromeAuthServerArray?.contains(chromeDomain))!) {
                chromeAuthServerArray?.append(chromeDomain)
                change = true
            }
        } else {
            chromeAuthServerArray = [chromeDomain]
            change = true
        }

        let chromeAuthNegotiate = chromeDefaults?.string(forKey: "AuthNegotiateDelegateWhitelist")
        var chromeAuthNegotiateArray = chromeAuthNegotiate?.components(separatedBy: ",")

        if chromeAuthNegotiateArray != nil {
            if !((chromeAuthNegotiateArray?.contains(chromeDomain))!) {
                chromeAuthNegotiateArray?.append(chromeDomain)
                change = true
            }
        } else {
            chromeAuthNegotiateArray = [chromeDomain]
            change = true
        }

        // write it back

        if change {
            chromeDefaults?.set(chromeAuthServerArray?.joined(separator: ","), forKey: "AuthServerWhitelist")
            chromeDefaults?.set(chromeAuthNegotiateArray?.joined(separator: ","), forKey: "AuthNegotiateDelegateWhitelist")
        }
    }
}

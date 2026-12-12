import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct DanielDiskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    @StateObject private var assistant = AssistantModel()

    var body: some Scene {
        WindowGroup("DanielDisk") {
            ContentView()
                .environmentObject(model)
                .environmentObject(assistant)
                .onAppear { assistant.app = model }
                .frame(minWidth: 1000, minHeight: 660)
        }
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") { model.scanFolder() }.keyboardShortcut("o")
                Button("Rescan") { model.rescan() }.keyboardShortcut("r")
                    .disabled(model.phase != .results)
                Button("Show Disks") { model.goHome() }.keyboardShortcut("1")
            }
            CommandMenu("Assistant") {
                Button(model.showAssistant ? "Hide Assistant" : "Show Assistant") { model.showAssistant.toggle() }
                    .keyboardShortcut("k")
                Button("New Conversation") { assistant.newConversation(); model.showAssistant = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                Button("Back") { model.goBack() }.keyboardShortcut("[")
                    .disabled(!model.canGoBack)
                Button("Forward") { model.goForward() }.keyboardShortcut("]")
                    .disabled(!model.canGoForward)
                Button("Enclosing Folder") { model.goUp() }.keyboardShortcut(.upArrow)
                    .disabled(!model.canGoUp)
            }
        }
    }
}

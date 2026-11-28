//
//  RayonApp+iOS.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/2.
//

#if os(iOS)
    import RayonModule
    import RayonTerminal
    import SwiftUI

    extension RayonApp {
        /// The UIKit answers to the dialogs RayonModule asks for.
        @MainActor static func installPlatformHandlers() {
            FileTransferManager.shared.onError = { Indicator.error($0) }
            FileTransferManager.shared.onConfirm = { message, completion in
                Indicator.confirm(message: "\(message)", destructive: true, confirmation: completion)
            }
            FileTransferManager.shared.onAutoOpen = { context in
                SessionNavigation.shared.reveal(.server(context.machine.id), tool: .files)
            }
            FileTransferManager.shared.onDownloadCompleted = {
                Indicator.success("Download Completed", message: "Saved to Files")
            }
            TerminalManager.shared.onAutoOpen = { context in
                if TerminalFocus.shared.isShowingSiblings(of: context) {
                    TerminalFocus.shared.bringForward(context)
                }
                SessionNavigation.shared.reveal(terminal: context)
            }
            HostKeyTrust.prompt = { await Indicator.confirm($0) }
        }
    }

    /// The window: a tab bar on iPhone, a sidebar on iPad.
    struct RootView: View {
        @EnvironmentObject var store: RayonStore

        var body: some View {
            ContentView()
                .onOpenURL { url in
                    // uuremote:// external integration callbacks arrive on
                    // the app's own rayon:// scheme.
                    UULocalBridge.handleCallback(url)
                }
            #if DEBUG
                .fullScreenCover(isPresented: .constant(ProcessInfo.processInfo.environment["RAYON_PREVIEW_EDITOR"] != nil)) {
                    EditorPreviewScreen()
                }
            #endif
                .onAppear {
                    SettingsEffects.start()
                    if let problem = store.launchProblem {
                        Indicator.alert("\(problem)")
                    }
                    #if DEBUG
                        runPreviewHooks()
                    #endif
                }
                .sheet(isPresented: .constant(!store.licenseAgreed)) {
                    AgreementView()
                        .rxSolidBars()
                        .interactiveDismissDisabled()
                }
        }
    }
#endif

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Centralizes disposable cache and off-screen resource trimming across the
/// native chat stack when iOS backgrounds the app or signals memory pressure.
///
/// Kept deliberately cheap and synchronous for main-actor caches so the work
/// finishes well before iOS suspends the process after `didEnterBackground`.
@MainActor
public enum NativeChatMemoryTrim {
    public enum Reason: String, Sendable {
        case background
        case memoryWarning
    }

    #if os(iOS)
    private static var observersInstalled = false

    /// Install process-wide background and memory-warning observers once.
    public static func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                trim(reason: .background)
            }
        }
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                trim(reason: .memoryWarning)
            }
        }
    }
    #endif

    /// Releases disposable native-chat bitmaps, layout caches, inline artefact
    /// web views, and off-screen list row backing stores.
    public static func trim(reason: Reason) {
        let aggressive = reason == .memoryWarning

        NativeChatImagePreloader.shared.purgeImageCache()
        NativeArtefactSessionCache.shared.purgeInlineWebViews()
        NativeChatMarkdownDocument.purgeCache()
        NativeMarkdownReport.purgeCache()
        NativeMarkdownMathRaster.purgeCache()
        RipulCmsHooks.purgeMessageBlocks.value?()
        Task {
            await NativeMermaidRenderer.shared.purgeCache()
        }

        #if canImport(UIKit)
        NativeChatDrawnText.purgeCaches(includeParsed: aggressive)
        NativeDrawnCode.purgeCache()
        #endif

        if aggressive {
            NativeChatMessageParts.purgeCache()
            RipulAvatarImageCache.shared.purgeCache()
        }

        #if os(iOS)
        NativeChatListMoves.trimAllForMemoryPressure(reason: reason)
        #endif
    }
}

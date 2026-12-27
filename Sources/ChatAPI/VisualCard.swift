import SwiftUI
import WebKit

// Only asynchronous measurements contribute to this preference. Ordinary
// drags and opening a disclosure do not send scroll commands.
struct PreviewMeasurements: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat,nextValue: () -> CGFloat) { value += nextValue() }
}

private struct ReplyViewportKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1024
}

extension EnvironmentValues {
    var replyViewportHeight: CGFloat {
        get { self[ReplyViewportKey.self] }
        set { self[ReplyViewportKey.self] = newValue }
    }
}

// A card keeps its measured height as it leaves the viewport. Only nearby
// previews need a WebKit process, even when a thread contains many formulas.
struct VisualCard: View {
    let spec: VisualSpec
    @State private var nearby = false
    @State private var height: CGFloat?
    @State private var failed = false
    @State private var showCode = false
    @State private var expanded = false
    @Environment(\.replyViewportHeight) private var viewport
    @Environment(\.replyContentWidth) private var width
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo:.body) private var size: CGFloat = 17
    private var room: CGFloat { max(80,width - (spec.compact ? 0 : 24)) }
    private var tooLarge: Bool { spec.source.utf8.count > 320_000 }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            if !spec.compact || failed || showCode || tooLarge {
                HStack(spacing:9) {
                    Label(spec.kind.title,systemImage:spec.kind.symbol)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength:0)
                    if !failed && !tooLarge {
                        Button { showCode.toggle() } label: {
                            Image(systemName:showCode ? "eye" : "chevron.left.forwardslash.chevron.right")
                                .frame(width:34,height:36)
                        }.accessibilityLabel(showCode ? "查看预览" : "查看原文")
                    }
                    Button { UIPasteboard.general.string = spec.source } label: {
                        Image(systemName:"doc.on.doc").frame(width:34,height:36)
                    }.accessibilityLabel("复制原文")
                    if !failed && !tooLarge {
                        Button { expanded = true } label: {
                            Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:34,height:36)
                        }.accessibilityLabel("全屏查看")
                    }
                }
                .buttonStyle(.plain)
            }
            if failed || tooLarge || showCode {
                if failed || tooLarge {
                    Text(tooLarge ? "仅显示开头，点复制可获取完整原文" : "无法预览，已保留原文")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    Text(verbatim:tooLarge ? String(spec.source.prefix(6000)) + "\n…" : spec.source)
                        .font(.system(.footnote,design:.monospaced))
                        .fixedSize().textSelection(.enabled)
                }
                .fixedSize(horizontal:false,vertical:true)
            } else {
                ZStack {
                    if nearby {
                        LocalVisual(spec:spec,width:room,dark:scheme == .dark,size:size,fullscreen:false) { measured in
                            if let measured { height = measured } else { failed = true }
                        }
                        .id(PreviewSize(width:room,size:size,dark:scheme == .dark))
                        .allowsHitTesting(false)
                    }
                    if height == nil { ProgressView().controlSize(.small) }
                }
                .frame(maxWidth:.infinity)
                .frame(height:min(height ?? spec.kind.estimate,520))
                .clipShape(RoundedRectangle(cornerRadius:spec.compact ? 0 : 10))
                .contentShape(Rectangle())
                .onTapGesture { expanded = true }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(spec.kind.title + "，轻点全屏查看")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { expanded = true }
                .contextMenu {
                    Button("复制原文") { UIPasteboard.general.string = spec.source }
                    Button("查看原文") { showCode = true }
                }
                if let height, height > 520 {
                    Label("轻点展开完整内容",systemImage:"arrow.up.left.and.arrow.down.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(spec.compact ? 0 : 12)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(.primary.opacity(spec.compact ? 0 : 0.038),in:RoundedRectangle(cornerRadius:19))
        .onGeometryChange(for:Bool.self) { geometry in
            let rect = geometry.frame(in:.named("feed"))
            return rect.maxY >= -240 && rect.minY < viewport + 240
        } action: { nearby = $0 }
        .preference(key:PreviewMeasurements.self,value:min(height ?? 0,520))
        .fullScreenCover(isPresented:$expanded) { VisualDetail(spec:spec) }
    }
}

private struct PreviewSize: Hashable {
    let width: CGFloat
    let size: CGFloat
    let dark: Bool
}

private struct VisualDetail: View {
    let spec: VisualSpec
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo:.body) private var size: CGFloat = 17
    @State private var raw = false
    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                if raw {
                    ScrollView([.vertical,.horizontal]) {
                        Text(verbatim:spec.source).font(.system(.footnote,design:.monospaced))
                            .textSelection(.enabled).fixedSize().padding(16)
                    }
                } else {
                    LocalVisual(spec:spec,width:frame.size.width,dark:scheme == .dark,size:size,fullscreen:true) {
                        if $0 == nil { raw = true }
                    }.id(PreviewSize(width:frame.size.width,size:size,dark:scheme == .dark))
                }
            }
            .navigationTitle(spec.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    Button(raw ? "预览" : "原文") { raw.toggle() }
                    Button { UIPasteboard.general.string = spec.source } label: {
                        Image(systemName:"doc.on.doc")
                    }.accessibilityLabel("复制原文")
                }
            }
        }
    }
}

private struct LocalVisual: UIViewRepresentable {
    let spec: VisualSpec
    let width: CGFloat
    let dark: Bool
    let size: CGFloat
    let fullscreen: Bool
    let completed: (CGFloat?) -> Void

    // The document is constant. Model output only enters as a structured argument
    // in an isolated content world, never inside a script or HTML template.
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; connect-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; frame-src 'none'; base-uri 'none'; form-action 'none'">
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6">
    <style>*{box-sizing:border-box}body{margin:0;font-family:-apple-system,sans-serif}#stage{display:flow-root;overflow-wrap:anywhere;line-height:1.58}p{margin:0 0 .6em}p:last-child{margin-bottom:0}table{border-collapse:collapse}td,th{border-bottom:1px solid #8885;padding:10px;text-align:left;vertical-align:top}pre{white-space:pre-wrap}svg{display:block}</style>
    </head><body><main id="stage"></main></body></html>
    """

    // Share an ephemeral store between offline previews only. Never use the
    // browser session that opens search results.
    private static let previewStore = WKWebsiteDataStore.nonPersistent()

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.previewStore
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame:.zero,configuration:config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = fullscreen
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(Self.page,baseURL:nil)
        return view
    }

    func updateUIView(_ view: WKWebView,context: Context) {}

    static func dismantleUIView(_ view: WKWebView,coordinator: Coordinator) {
        coordinator.cancel()
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        private let item: LocalVisual
        private var task: Task<Void,Never>?
        private var timeout: Task<Void,Never>?
        private var ended = false
        init(_ item: LocalVisual) { self.item = item }

        func cancel() {
            ended = true
            task?.cancel()
            timeout?.cancel()
        }

        private func finish(_ value: CGFloat?) {
            guard !ended else { return }
            cancel()
            item.completed(value)
        }

        func webView(_ webView: WKWebView,decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let blank = action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true
            decisionHandler(blank ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView,didFail navigation: WKNavigation!,withError error: Error) { finish(nil) }
        func webView(_ webView: WKWebView,didFailProvisionalNavigation navigation: WKNavigation!,withError error: Error) { finish(nil) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if ended && webView.navigationDelegate != nil { item.completed(nil) }
            else { finish(nil) }
        }

        func webView(_ webView: WKWebView,didFinish navigation: WKNavigation!) {
            guard task == nil, !ended else { return }
            timeout = Task { [weak self] in
                try? await Task.sleep(for:.seconds(14))
                if !Task.isCancelled { self?.finish(nil) }
            }
            task = Task { [weak self,weak webView] in
                guard let self,let webView else { return }
                do {
                    let assets = try await VisualResources.shared.load(item.spec.kind)
                    try Task.checkCancellation()
                    webView.evaluateJavaScript(assets.library,in:nil,in:.defaultClient) { [weak self,weak webView] loaded in
                        guard let self,let webView,!self.ended else { return }
                        guard case .success = loaded else { self.finish(nil); return }
                        let item = self.item
                        let args: [String:Any] = ["kind":item.spec.kind.rawValue,"source":item.spec.source,
                            "width":Double(item.width),"dark":item.dark,"fontSize":Double(item.size),
                            "full":item.fullscreen,"css":assets.css]
                        webView.callAsyncJavaScript(assets.renderer,arguments:args,in:nil,in:.defaultClient) { [weak self] result in
                            guard case .success(let value) = result,let number = value as? NSNumber,
                                  number.doubleValue.isFinite,number.doubleValue > 0 else {
                                self?.finish(nil)
                                return
                            }
                            self?.finish(ceil(CGFloat(number.doubleValue)) + 2)
                        }
                    }
                } catch { finish(nil) }
            }
        }
    }
}

private actor VisualResources {
    static let shared = VisualResources()
    private var cache: [String:String] = [:]
    struct Assets: Sendable {
        let library: String
        let renderer: String
        let css: String
    }

    private func read(_ name: String) throws -> String {
        if let data = cache[name] { return data }
        guard let file = Bundle.main.url(forResource:name,withExtension:nil)
                ?? Bundle.main.url(forResource:name,withExtension:nil,subdirectory:"Resources") else {
            throw AppError("预览资源缺失")
        }
        let data = try String(contentsOf:file,encoding:.utf8)
        cache[name] = data
        return data
    }

    func load(_ kind: VisualSpec.Kind) throws -> Assets {
        let names: [String]
        var css = ""
        switch kind {
        case .mermaid: names = ["mermaid","dompurify"]
        case .echarts,.chart: names = [kind.rawValue]
        case .html,.svg: names = ["dompurify"]
        case .mathTable,.mathText,.latex:
            names = ["katex","marked","dompurify"]
            css = try read("katex.css")
        }
        let script = try names.map { try read($0 + ".min.js") }.joined(separator:"\n;\n")
        return try Assets(library:script + "\n;void 0;",renderer:read("VisualRender.js"),css:css)
    }
}

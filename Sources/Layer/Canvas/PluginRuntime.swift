import AppKit
import LayerCore
import WebKit

/// A view receives one in-memory document, without a base URL, path, bookmark or ambient data store.
/// Only the sandboxed child runs the reviewed ES module. Never evaluate an ordinary card or backup.
@MainActor
final class PluginRuntime: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    weak var model: Workspace?
    let placement: UUID
    let instance: UUID
    let installation: UUID
    let pluginID: String
    let folder: UUID
    let paths: LibraryPaths
    private(set) weak var web: WKWebView?
    private(set) var ready = false
    private var closed = false
    private(set) var child: WKFrameInfo?
    private var deadline: DispatchWorkItem?
    private var revision = -1
    private var mainStarted = false
    private var childStarted = false
    private static var rules: WKContentRuleList?
    private static var waiting = [(WKContentRuleList?) -> Void]()
    var onFailure: ((String) -> Void)?
    var onReady: (() -> Void)?

    init(_ placement: PluginPlacement, tool: InstalledPlugin, model: Workspace) {
        self.model = model
        self.placement = placement.id
        instance = placement.instanceID
        installation = tool.installation
        pluginID = tool.id
        folder = placement.folderID
        paths = model.paths
    }

    // Only an explicit transfer of this exact session can outlive the board.
    private var active: PluginInstance? {
        guard !closed, let model, model.host?.suspended == false, model.paths == paths,
            model.floatingPrompter?.runtime === self ||
                (model.surface == .board && model.page == nil && model.currentID == folder),
            model.state.folder(folder)?.archived == false,
            let place = model.state.activePlugin(placement), place.folderID == folder, place.instanceID == instance,
            let record = model.state.pluginInstances[instance], record.pluginID == pluginID,
            let tool = model.installedPlugins[pluginID], tool.installation == installation, tool.enabled,
            model.pluginGrants[pluginID] == installation else { return nil }
        return record
    }

    var canUseBundledAction: Bool {
        guard ready, active != nil, let tool = model?.installedPlugins[pluginID] else { return false }
        return BundledPlugin.matches(tool)
    }

    // Compile once for all views. Permit only the in-memory document and module.
    // Never start a plugin if the separate content blocker cannot be installed.
    private static func withOfflineRules(_ apply: @escaping (WKContentRuleList?) -> Void) {
        if let rules { apply(rules); return }
        guard let store = WKContentRuleListStore.default() else { apply(nil); return }
        waiting.append(apply)
        guard waiting.count == 1 else { return }
        let policy = #"""
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^about:srcdoc$"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}}
        ]
        """#
        store.compileContentRuleList(forIdentifier: "cn.chenstudio.Layer.offline.v1", encodedContentRuleList: policy) { list, error in
            rules = error == nil ? list : nil
            let callbacks = waiting
            waiting.removeAll()
            for callback in callbacks { callback(rules) }
        }
    }

    func start(_ package: PluginPackage) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isElementFullscreenEnabled = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "layer")
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = self
        browser.uiDelegate = self
        browser.allowsBackForwardNavigationGestures = false
        browser.allowsLinkPreview = false
        browser.underPageBackgroundColor = .clear
        browser.unregisterDraggedTypes()
        web = browser
        let timeout = DispatchWorkItem { [weak self] in self?.fail("插件启动超时") }
        deadline = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        Self.withOfflineRules { [weak self, weak browser] list in
            guard let self, !self.closed, let browser, browser === self.web else { return }
            guard let list else { self.fail("离线保护未就绪"); return }
            browser.configuration.userContentController.add(list)
            browser.loadHTMLString(Self.document(package), baseURL: nil)
        }
        return browser
    }

    private func snapshot(_ item: PluginInstance) -> [String: Any] {
        var object = item.state.object
        object["revision"] = item.revision
        return object
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.webView === web, !message.frameInfo.isMainFrame, let item = active, let model,
            let text = message.body as? String, text.utf8.count <= 131_072,
            let body = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let op = body["op"] as? String else { replyHandler(["code": "CLOSED"], nil); return }
        switch op {
        case "mount" where child == nil:
            child = message.frameInfo
            revision = item.revision
            replyHandler(snapshot(item), nil)
        case "ready" where child != nil && !ready:
            deadline?.cancel()
            ready = true
            replyHandler(true, nil)
            onReady?()
            update(item)
        case "save" where child != nil && ready:
            guard body.count == 4, let n = body["baseRevision"] as? NSNumber,
                CFGetTypeID(n) != CFBooleanGetTypeID(), let base = Int(exactly: n),
                let settings = body["settings"], let data = body["data"] else {
                replyHandler(["code": "INVALID"], nil)
                return
            }
            do {
                let state = try PluginState(settings: settings, data: data)
                let result = try model.library.savePlugin(state, placement: placement, instance: instance, baseRevision: base)
                revision = result.revision
                replyHandler(snapshot(result), nil)
                model.canvas?.deliverPluginUpdate(result)
            } catch PluginSaveError.conflict {
                revision = item.revision
                replyHandler(["code": "CONFLICT", "current": snapshot(item)], nil)
            } catch {
                replyHandler(["code": (error as? PluginSaveError)?.rawValue ?? "IO_ERROR"], nil)
            }
        case "failed":
            replyHandler(true, nil)
            fail("插件运行出错")
        default: replyHandler(["code": "INVALID"], nil)
        }
    }

    func update(_ value: PluginInstance) {
        guard ready, value.id == instance, value.revision > revision, let child, active != nil else { return }
        revision = value.revision
        web?.callAsyncJavaScript("return window.layerUpdate(value)", arguments: ["value": snapshot(value)],
                                 in: child, in: .page) { [weak self] result in
            if case .failure = result { self?.fail("无法同步插件数据") }
        }
    }

    func stop() {
        guard !closed else { return }
        closed = true
        deadline?.cancel()
        deadline = nil
        if let web {
            web.configuration.userContentController.removeScriptMessageHandler(forName: "layer", contentWorld: .page)
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.stopLoading()
            if let child {
                web.callAsyncJavaScript("window.layerStop?.()", arguments: [:], in: child, in: .page, completionHandler: nil)
            }
            web.removeFromSuperview()
        }
        child = nil
        ready = false
        onReady = nil
        onFailure = nil
    }
    private func fail(_ message: String) {
        guard !closed else { return }
        let report = onFailure
        stop()
        report?(message)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail("插件进程已退出") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail("插件未能加载") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail("插件未能启动") }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url?.absoluteString
        if !closed, let target = action.targetFrame, action.navigationType == .other {
            if target.isMainFrame && !mainStarted && url == "about:blank" {
                mainStarted = true
                decisionHandler(.allow)
                return
            }
            if !target.isMainFrame && !childStarted && mainStarted && url == "about:srcdoc" {
                childStarted = true
                decisionHandler(.allow)
                return
            }
        }
        decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    #if compiler(>=6.4)
    @available(macOS 27.0, *)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    #endif

    private static func document(_ package: PluginPackage) -> String {
        func encode(_ string: String) -> String { Data(string.utf8).base64EncodedString() }
        let nonce = UUID().uuidString
        // There are no interpolated plugin strings in executable HTML. Only the verified bytes enter the opaque frame.
        let frame = #"""
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta http-equiv="x-dns-prefetch-control" content="off">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'; worker-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-\#(nonce)' blob:">
        <meta name="referrer" content="no-referrer">
        <style>
        :root{color-scheme:light dark;--layer-text:#172334;--layer-secondary:#425671;--layer-control:rgba(255,255,255,.70);
          --layer-stroke:rgba(26,48,89,.19);--layer-accent:#155db6;font:13px -apple-system,system-ui;color:var(--layer-text)}
        @media(prefers-color-scheme:dark){:root{--layer-text:#f5f8ff;--layer-secondary:#ccd8e9;--layer-control:rgba(13,24,41,.48);
          --layer-stroke:rgba(215,230,255,.24);--layer-accent:#aed6ff}}
        html,body,#root{margin:0;min-height:100%;background:transparent}
        @media(prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
        @media(prefers-contrast:more){:root{--layer-stroke:CanvasText;--layer-secondary:CanvasText}}
        </style></head><body><div id="root"></div>
        <script nonce="\#(nonce)">
        (async () => {
          "use strict";
          const send = window.webkit.messageHandlers.layer.postMessage.bind(window.webkit.messageHandlers.layer);
          const request = message => send(JSON.stringify(message));
          const failed = () => request({op:"failed"}).catch(() => {});
          addEventListener("error", failed);
          addEventListener("unhandledrejection", failed);
          try {
            for (const [object, keys] of [
              [window, ["RTCPeerConnection","webkitRTCPeerConnection","RTCDataChannel","WebTransport","WebSocket","Worker","SharedWorker","BroadcastChannel","Notification","PaymentRequest","open","showOpenFilePicker","EventSource","webkitRequestFileSystem"]],
              [Navigator.prototype, ["clipboard","geolocation","mediaDevices","serviceWorker","share","sendBeacon","credentials","storage"]]
            ]) for (const key of keys) Object.defineProperty(object,key,{value:undefined,writable:false,configurable:false});
            document.addEventListener("drop",event=>event.preventDefault(),true);
            document.addEventListener("dragover",event=>event.preventDefault(),true);
            const decode = s => new TextDecoder().decode(Uint8Array.from(atob(s), c => c.charCodeAt(0)));
            const root = document.getElementById("root");
            const style = document.createElement("style");
            style.textContent = decode("\#(encode(package.css))");
            document.head.append(style);
            root.innerHTML = decode("\#(encode(package.html))");
            const url = URL.createObjectURL(new Blob([decode("\#(encode(package.script))")],{type:"text/javascript"}));
            const tool = await import(url);
            URL.revokeObjectURL(url);
            if (Object.keys(tool).length!==3 || !["mount","update","unmount"].every(k=>typeof tool[k]==="function")) throw Error();
            const controller = new AbortController();
            const immutable = obj => {
              if(obj && typeof obj==="object") { for (const v of Object.values(obj)) immutable(v); Object.freeze(obj); }
              return obj;
            };
            const snapshot = await request({op:"mount"});
            if (snapshot.code) return;
            const save = async input => {
              if(controller.signal.aborted) throw {code:"CLOSED"};
              let body;
              try {
                body = JSON.stringify({op:"save",baseRevision:input.baseRevision,settings:input.settings,data:input.data},
                  (k,v)=>{ if(typeof v==="number"&&!Number.isFinite(v) || ["undefined","function","symbol"].includes(typeof v)) throw Error(); return v; });
              } catch { throw {code:"INVALID"}; }
              if (new TextEncoder().encode(body).length>33000) throw {code:"TOO_LARGE"};
              const result = await send(body);
              if(result.code) throw result;
              return immutable(result);
            };
            window.layerStop = () => { controller.abort(); tool.unmount(); };
            window.layerUpdate = value => tool.update(immutable(value));
            await tool.mount(Object.freeze({root,snapshot:immutable(snapshot),signal:controller.signal,save}));
            await request({op:"ready"});
          } catch { failed(); }
        })();
        </script></body></html>
        """#
        let html = frame.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><meta charset="utf-8"><meta name="color-scheme" content="light dark">
        <meta http-equiv="x-dns-prefetch-control" content="off">
        <style>
        html,body,iframe{border:0;margin:0;width:100%;height:100%;display:block;overflow:hidden;background:transparent}
        html{background:linear-gradient(150deg,#f3f6fa,#e5ebf2)}
        @media(prefers-color-scheme:dark){html{background:linear-gradient(150deg,#303a47,#202933)}}
        </style>
        <iframe title="插件内容" sandbox="allow-scripts" allow="camera 'none'; microphone 'none'; geolocation 'none'; clipboard-read 'none'; clipboard-write 'none'" srcdoc="\(html)"></iframe>
        """
    }
}

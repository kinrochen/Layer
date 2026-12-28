#if DEBUG || LAYER_QA
import AppKit
import LayerCore
import WebKit

extension AppDelegate {
    /// Only a named resource in the QA build runs. All writes go to a fresh test home.
    func inspectPlugins(_ root: URL) async throws {
        guard let model else { throw LayerError("缺少工作台") }
        let target = ProcessInfo.processInfo.environment["LAYER_QA_PLUGIN"] ?? "night-train"
        let bundled = model.availablePlugins.first { $0.id == "studio.chen." + target }
        let template = target == "template" ? Bundle.main.url(forResource: "AspectRatio", withExtension: "layerplugin") : nil
        guard let url = bundled?.url ?? template else { throw LayerError("缺少测试插件 \(target)") }
        model.open(as: .board)
        try await Task.sleep(nanoseconds: 350_000_000)
        guard let canvas = model.canvas else { throw LayerError("缺少画布") }
        func check(_ ok: Bool, _ reason: String) throws { if !ok { throw LayerError(reason) } }
        func wait(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
        func shot(_ view: NSView, _ file: String) throws {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw LayerError("无法生成界面快照") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent(file + ".png"))
        }
        func running(_ id: UUID) async throws -> PluginRuntime {
            for _ in 0..<140 {
                if let tile = canvas.pluginTiles[id] {
                    if let reason = tile.failure { throw LayerError(reason) }
                    if let runtime = tile.runtime, runtime.ready { return runtime }
                }
                await wait(100)
            }
            throw LayerError("未挂载插件，画布 \(canvas.bounds)，位置数 \(canvas.pluginTiles.count)")
        }
        func evaluate(_ runtime: PluginRuntime, _ code: String) async throws -> String {
            guard let frame = runtime.child, let web = runtime.web else { throw LayerError("未找到插件视图") }
            return try await withCheckedThrowingContinuation { continuation in
                web.callAsyncJavaScript(code, arguments: [:], in: frame, in: .page) { result in
                    continuation.resume(with: result.map { $0 as? String ?? "" })
                }
            }
        }

        func snapshot(_ view: PluginRuntime, _ name: String) async throws {
            guard let web = view.web else { throw LayerError("缺少插件视图") }
            let image = try await web.takeSnapshot(configuration: nil)
            guard let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
                  let png = rep.representation(using: .png, properties: [:]) else { throw LayerError("无法拍摄插件") }
            try png.write(to: root.appendingPathComponent("plugin-" + name + ".png"))
        }
        if target == "night-train" {
            let privateBoard = NSPasteboard.withUniqueName()
            defer { privateBoard.releaseGlobally() }
            try PluginDevelopmentGuide.copy(to: privateBoard)
            guard let source = privateBoard.string(forType: .string),
                  let guide = Bundle.main.url(forResource: "LayerPluginGuide", withExtension: "md") else {
                throw LayerError("缺少插件开发规范")
            }
            try check(source == (try String(contentsOf: guide, encoding: .utf8)), "复制开发规范不完整")
            try source.write(to: root.appendingPathComponent("plugin-clipboard.md"), atomically: true, encoding: .utf8)
            NSApp.appearance = NSAppearance(named: .darkAqua)
            showSettings(tab: 3)
            await wait(620)
            if let view = settings?.contentView { try shot(view, "plugin-library") }
            settings?.performClose(nil)
            print("QA isolated developer guide passed")
        }
        let package = try PluginPackage(directory: url)
        if let bundled {
            try check(package.manifest.id == bundled.id && package.manifest.name == bundled.name, "内置插件信息不匹配")
            let menu = NSMenu()
            model.populatePlugins(menu)
            try check(menu.item(withTitle: bundled.installTitle) != nil, "缺少插件安装入口")
        }
        let store = model.pluginStore
        if target == "palette" {
            // Exercise the upgrade path without running the substitute package.
            let old = root.appendingPathComponent("Old.layerplugin")
            try FileManager.default.copyItem(at: url, to: old)
            let manifest = old.appendingPathComponent("manifest.json")
            guard var fields = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
            else { throw LayerError("测试清单无法解析") }
            fields["version"] = "1.0.0"
            try JSONSerialization.data(withJSONObject: fields).write(to: manifest)
            let previous = try store.install(PluginPackage(directory: old))
            try check(!BundledPlugin.matches(previous) && BundledPlugin.update(for: previous)?.url == url, "未识别旧版色卡")
        }
        let tool = try store.install(package)
        try store.approve(tool, in: model.paths)
        model.reloadPlugins()
        if let bundled {
            try check(BundledPlugin.matches(tool) && BundledPlugin.update(for: tool) == nil, "随附包匹配错误")
            let menu = NSMenu()
            model.populatePlugins(menu)
            try check(menu.item(withTitle: bundled.installTitle) == nil && menu.item(withTitle: bundled.name) != nil,
                      "已安装插件的添加入口错误")
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        model.addPlugin(tool.id, confirmedUpgrade: true)
        guard let p = model.pluginFrames.first else { throw LayerError("没有添加位置") }
        let a = try await running(p.id)
        func compact() async throws {
            NSApp.appearance = NSAppearance(named: .aqua)
            var position = p.position
            position.width = Double(tool.manifest.minWidth)
            position.height = Double(tool.manifest.minHeight) + PluginPlacement.titleHeight
            try model.library.positionPlugin(p.id, in: p.folderID, at: position)
            model.refresh()
            await wait(450)
        }
        func checkView(_ view: PluginRuntime, _ name: String, _ code: String) async throws {
            let result = try await evaluate(view, """
                const $ = id => document.getElementById(id);
                const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
                const change = (id, value) => {
                    $(id).value = value;
                    $(id).dispatchEvent(new Event('input', {bubbles:true}));
                    $(id).dispatchEvent(new Event('change', {bubbles:true}));
                };
                \(code)
                await wait(250);
                if (document.documentElement.scrollWidth > innerWidth + 2 ||
                    document.documentElement.scrollHeight > innerHeight + 2) return '插件内容超出边界';
                return 'ok';
                """)
            try check(result == "ok", "\(name) · \(result)")
            try await snapshot(view, name)
        }
        func reopenCompact() async throws -> PluginRuntime {
            model.open(as: .tray)
            await wait(100)
            try check(!a.ready, "切换到托盘后插件仍在运行")
            model.open(as: .board)
            let reopened = try await running(p.id)
            try await compact()
            return reopened
        }
        if target == "palette" {
            let sample = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)
            var hidBoard = false
            await paletteSampler.start(a) {
                hidBoard = self.paletteSampler.isSampling && model.enteringSheet && !self.board.isVisible
                return sample
            }
            try check(hidBoard && board.isVisible && !model.enteringSheet && a.ready, "吸色前后未正确恢复工作台")
            try await checkView(a, "palette-sampled", """
                if ($('hex').value !== '#336699' || $('picker').value !== '#336699') return '未回填屏幕颜色';
                """)
            if let tile = canvas.pluginTiles[p.id] { try shot(tile, "palette-tile") }
            await paletteSampler.start(a) { nil }
            try check(try await evaluate(a, "return document.getElementById('hex').value") == "#336699" &&
                      board.isVisible && !paletteSampler.isSampling, "取消吸色丢失待收藏颜色")
            await paletteSampler.start(a) { NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1) }
            try await checkView(a, "palette-pending", """
                if ($('hex').value !== '#336699 #FF0000') return '未保留多次吸色';
                change('hex', '');
                """)
            try await checkView(a, "palette-gallery", """
                $('inspire').click();
                if ($('presets').children.length !== 16) return '缺少内置配色';
                """)
            var sampledInGallery = false
            await paletteSampler.start(a) { sampledInGallery = true; return sample }
            try check(!sampledInGallery, "查看预设时误启动吸色")
            try await checkView(a, "palette-preview", """
                $('presets').children[0].click();
                $('all').click();
                if ($('value').value !== '#4E6D58 #ABCCBE #E3CACF #9F6E71 #41507B') return '配色预览错误';
                """)
            try check(model.state.pluginInstances[p.instanceID]?.revision == 0, "浏览预设不应写入数据")
            try await checkView(a, "palette-collected", """
                $('collect').click();
                await wait(240);
                if (!$('groups').selectedOptions[0].textContent.includes('睡莲池') ||
                    $('groups').options.length !== 2) return '收藏预设未生成独立分组';
                """)
            try await checkView(a, "palette", """
                $('create').click();
                change('draft', '春季发布会');
                $('apply').click();
                await wait(240);
                change('hex', '#abc, #ff0055 2a924e\\n#ABC');
                $('add').click();
                await wait(240);
                if ($('swatches').children.length !== 3) return '批量收藏或去重失败';
                $('swatches').children[1].click();
                const selected = () => $('value').value.slice($('value').selectionStart, $('value').selectionEnd);
                if (selected() !== '#FF0055') return '未选中单个色值';
                $('all').click();
                if (selected() !== '#AABBCC #FF0055 #2A924E') return '未选中整组色值';
                """)
            try await checkView(a, "palette-rgb", """
                change('format', 'rgb');
                await wait(240);
                if (!$('value').value.includes('rgb(255,0,85)')) return '整组格式转换失败';
                """)
            let reopened = try await reopenCompact()
            try await checkView(reopened, "palette-compact", """
                if (!$('groups').selectedOptions[0].textContent.includes('春季发布会') ||
                    $('swatches').children.length !== 3 || $('format').value !== 'rgb') return '配色组或偏好未恢复';
                if (!$('groups').options[1].textContent.includes('睡莲池')) return '收藏的配色丢失';
                $('swatches').children[1].click();
                if ($('value').value !== 'rgb(255,0,85)') return '色值未恢复';
                """)
            try await checkView(reopened, "palette-edit", """
                $('edit').click();
                change('draft', '#246');
                if ($('adjust').value !== '#224466') return '调色预览未更新';
                """)
            await paletteSampler.start(reopened) { sample }
            try await checkView(reopened, "palette-resampled", """
                if ($('draft').value !== '#336699' || $('adjust').value !== '#336699') return '编辑色卡时吸色失败';
                $('apply').click();
                await wait(240);
                if ($('value').value !== 'rgb(51,102,153)') return '吸色后保存失败';
                """)
            model.collapse(restoreFocus: false, immediately: true)
            print("QA plugins passed")
            return
        }
        if target == "teleprompter" {
            try await checkView(a, "script", """
                change('script', '今天我们从海边出发。\\n第二站，穿过松林，沿着海岸一直走到灯塔。\\n最后一站是码头。');
                """)
            try await checkView(a, "reading", """
                $('read').click();
                change('font', 32);
                change('speed', 15);
                $('next').click();
                if ($('reader').hidden) return '未进入提词';
                const before = $('tape').getBoundingClientRect().top;
                $('play').click();
                await wait(680);
                $('stage').dispatchEvent(new KeyboardEvent('keydown', {key:' ', code:'Space', bubbles:true, cancelable:true}));
                const paused = $('tape').getBoundingClientRect().top;
                if (paused >= before) return '没有滚动';
                await wait(180);
                if ($('tape').getBoundingClientRect().top !== paused) return '空格未暂停';
                """)
            let reopened = try await reopenCompact()
            try await checkView(reopened, "reading-compact", """
                if ($('reader').hidden || !$('tape').textContent.includes('第二站') ||
                    $('font').value !== '32' || $('speed').value !== '15') return '提词内容或偏好未恢复';
                const before = $('tape').getBoundingClientRect().top;
                await wait(200);
                if ($('tape').getBoundingClientRect().top !== before) return '重开自动播放';
                $('repeat').click();
                """)
            guard let tile = canvas.pluginTiles[p.id] else { throw LayerError("缺少提词器位置") }
            try shot(tile, "prompter-tile")
            _ = try await evaluate(reopened, "document.getElementById('play').click()")
            tile.useTool()
            guard let floating = model.floatingPrompter else { throw LayerError("提词器未置顶") }
            try check(floating.runtime === reopened && tile.runtime == nil && reopened.web?.window === floating.panel,
                      "未转移原有提词视图")
            try check(floating.panel.level == .floating && !floating.panel.hidesOnDeactivate &&
                      floating.panel.collectionBehavior.contains(.canJoinAllSpaces), "悬浮窗层级错误")
            let revision = model.state.pluginInstances[p.instanceID]?.revision
            model.collapse(restoreFocus: false, immediately: true)
            if NSApp.isActive { NSApp.deactivate() }
            await wait(300)
            let position = "return String(document.getElementById('tape').getBoundingClientRect().top)"
            let before = try await evaluate(reopened, position)
            await wait(3500)
            let after = try await evaluate(reopened, position)
            try check(floating.panel.isVisible && !board.isVisible && before != after &&
                      model.state.pluginInstances[p.instanceID]?.revision != revision, "离开工作台后提词器未继续滚动或保存")
            try await snapshot(reopened, "prompter-floating")
            let destination = try model.library.createFolder("同步口播")
            model.addPlugin(tool.id, use: .linked(p.id), folder: destination)
            await wait(450)
            guard let linked = model.pluginFrames.first, let placeholder = canvas.pluginTiles[linked.id] else {
                throw LayerError("缺失同步提词器位置")
            }
            try check(linked.instanceID == p.instanceID && placeholder.runtime == nil && reopened.ready,
                      "同步位置重复启动了提词器")
            floating.requestClose()
            let docked = try await running(linked.id)
            try check(!reopened.ready && model.floatingPrompter == nil && !floating.panel.isVisible, "悬浮窗未收回")
            try await checkView(docked, "prompter-docked", """
                if ($('play').textContent !== '继续' || !$('tape').textContent.includes('第二站')) return '提词进度未保留';
                """)
            placeholder.useTool()
            try check(model.floatingPrompter != nil, "同步位置不能置顶")
            model.setPluginEnabled(tool, false)
            try check(!docked.ready && model.floatingPrompter == nil, "插件停用后悬浮窗仍在运行")
            model.collapse(restoreFocus: false, immediately: true)
            print("QA plugins passed")
            return
        }
        if target == "night-train" {
            // The test clock is local to this QA frame. Never change system time or touch a real library.
            func stage(_ view: PluginRuntime, _ body: String, _ phase: String, _ shotName: String? = nil) async throws {
                let result = try await evaluate(view, """
                    const $ = id => document.getElementById(id);
                    const change = (id, value) => {
                        $(id).value = value;
                        $(id).dispatchEvent(new Event('input', {bubbles:true}));
                        $(id).dispatchEvent(new Event('change', {bubbles:true}));
                    };
                    \(body)
                    await new Promise(done => setTimeout(done, 250));
                    const root = $('train');
                    const overflow = document.documentElement.scrollWidth > innerWidth + 2 ||
                        document.documentElement.scrollHeight > innerHeight + 2;
                    return root.dataset.phase + (overflow ? ' overflow ' + [innerWidth,innerHeight,root.offsetHeight] : '');
                    """)
                try check(result == phase, "夜班列车 \(shotName ?? body) · 预期 \(phase)，实际 \(result)")
                if let shotName { try await snapshot(view, shotName) }
            }
            try check(tool.id == "studio.chen.night-train", "夜班列车编号不匹配")
            try await stage(a, "", "idle", "coast")
            try check(model.state.pluginInstances[p.instanceID]?.revision == 0, "初次加载不应保存")
            for route in ["snow", "alps", "mars", "tokyo"] {
                try await stage(a, "change('line','\(route)')", "idle", route)
            }
            try await stage(a, "$('book').click()", "book", "empty")
            try await stage(a, "$('back').click(); change('line','coast'); change('task','定下新版图标'); $('go').click()", "running")
            try await stage(a, "$('pause').click()", "paused", "pause")
            model.open(as: .tray)
            await wait(100)
            try check(!a.ready, "托盘未停止列车视图")
            model.open(as: .board)
            let b = try await running(p.id)
            try await stage(b, "", "paused")
            try await stage(b, "$('pause').click(); const real = Date.now; Date.now = () => real() + 720000;", "running", "ride")
            try await stage(b, "const prior = Date.now; Date.now = () => prior() + 900000; await new Promise(r => setTimeout(r,1100));", "arrived", "arrival")
            try await stage(b, "change('memo','下一步试浅色'); $('collect').click()", "idle")
            model.open(as: .tray)
            await wait(100)
            model.open(as: .board)
            let c = try await running(p.id)
            try await stage(c, "$('book').click()", "book", "ticket")
            try check(try await evaluate(c, "return document.body.innerText.includes('下一步试浅色') ? 'ok' : 'no'") == "ok", "车票没有恢复")
            try await stage(c, "$('back').click(); $('go').click();", "running")
            try await stage(c, "$('stop').click(); $('end').click()", "idle")
            try await compact()
            try await stage(c, "", "idle", "compact")
            try await stage(c, "$('book').click()", "book", "compact-ticket")
            model.collapse(restoreFocus: false, immediately: true)
            print("QA plugins passed")
            return
        }
        let read = "return document.getElementById('result').textContent"
        try check(try await evaluate(a, read) == "1920 × 1080", "初始画幅错误")
        try check(try await evaluate(a, """
            const input = document.getElementById('width');
            input.value = '1600'; input.dispatchEvent(new Event('change'));
            await new Promise(resolve => setTimeout(resolve, 100));
            const ratio = document.getElementById('ratio');
            ratio.value = '4:3'; ratio.dispatchEvent(new Event('change'));
            await new Promise(resolve => setTimeout(resolve, 100));
            return document.getElementById('result').textContent;
            """) == "1600 × 1200", "插件编辑未生效")
        try check(model.state.pluginInstances[p.instanceID]?.revision == 2, "没有保存插件内容")
        try check(try await evaluate(a, """
            try { localStorage.setItem('layer', 'blocked'); return 'storage'; } catch {}
            return typeof RTCPeerConnection + '/' + typeof navigator.clipboard
            """) == "undefined/undefined", "插件可读取外部能力")
        try check(try await evaluate(a, """
            const violation = new Promise(resolve => {
                document.addEventListener('securitypolicyviolation', e => resolve(e.effectiveDirective), {once:true});
                setTimeout(() => resolve('timeout'), 1000);
            });
            try { await fetch('https://plugin-test.invalid/'); return 'unexpected'; } catch {}
            return await violation;
            """) == "connect-src", "未拦截插件网络请求")
        await wait(250)
        if let tile = canvas.pluginTiles[p.id], let web = a.web {
            try shot(tile, "plugin-frame")
            let image = try await web.takeSnapshot(configuration: nil)
            if let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data: data) {
                try rep.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("plugin-view.png"))
            }
            let before = tile.frame
            canvas.focusPlugin(p.id)
            canvas.togglePluginZoom()
            await wait(180)
            try check(tile.frame.width > before.width, "空格放大无效")
            canvas.togglePluginZoom()
            await wait(130)
            try check(abs(tile.frame.width - before.width) < 2, "没有还原缩放")
        }
        let second = try model.library.createFolder("视频")
        model.addPlugin(tool.id, use: .linked(p.id), folder: second)
        guard let linked = model.pluginFrames.first else { throw LayerError("未同步位置") }
        let b = try await running(linked.id)
        try check(!a.ready && linked.instanceID == p.instanceID, "切换工作夹后旧会话还在运行")
        try check(try await evaluate(b, read) == "1600 × 1200", "同步数据错误")
        model.addPlugin(tool.id, use: .settings(p.id), folder: second)
        guard let other = model.pluginFrames.first(where: { $0.id != linked.id }) else { throw LayerError("缺少独立位置") }
        let c = try await running(other.id)
        try check(try await evaluate(c, read) == "1920 × 1440", "沿用设置失败")
        showSettings(tab: 3)
        await wait(680)
        if let view = settings?.contentView { try shot(view, "plugin-settings") }
        settings?.performClose(nil)
        model.setPluginEnabled(tool, false)
        await wait(180)
        try check(canvas.pluginTiles.values.allSatisfy { $0.runtime == nil }, "停用后仍在运行")
        model.setPluginEnabled(tool, true)
        _ = try await running(linked.id)
        model.open(as: .tray)
        await wait(100)
        try check(canvas.pluginTiles.isEmpty, "托盘内插件没有停止")
        model.open(as: .board)
        let reopened = try await running(linked.id)
        try check(try await evaluate(reopened, read) == "1600 × 1200", "重开丢失数据")
        model.collapse(restoreFocus: false, immediately: true)
        print("QA plugins passed")
    }
}
#endif

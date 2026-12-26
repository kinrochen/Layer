#if DEBUG || LAYER_QA
import AppKit
import LayerCore

extension AppDelegate {
    func inspectSearchScope() async throws {
        guard let model else { throw LayerError("未启动工作区") }
        model.preferences = Preferences()
        model.preferences.width = 320
        model.finishLesson()
        let inbox = Folder.inboxID
        let other = try model.library.createFolder("往期影展")
        let intake = Intake(paths: model.paths)
        let local = try model.library.insert(intake.prepare([.text("场次表"), .text("安排\n核对场次")]), into: inbox).added
        try model.library.insert(intake.prepare([.text("场次"), .text("仅在外夹")]), into: other)
        try model.library.archive(other, archived: true)
        model.open(inbox, as: .tray)
        model.beginSearch()
        model.search.word = "场次"
        model.search.filter = .text
        model.search.archived = true
        model.query()
        try await waitForSearch()
        guard local.count == 2, let old = model.search.results.first, old.folderID == other else {
            throw LayerError("全部范围未优先返回外夹精确命中")
        }

        // Change scope again before the first query's queued Return can run.
        model.setSearchScope(.currentFolder)
        model.stepSearch(1)
        model.openFocusedResult()
        model.setSearchScope(.all)
        try await waitForSearch()
        guard model.page == .search, model.search.focus == 0, model.search.results.first == old else {
            throw LayerError("切换范围未取消上一次的方向键或回车")
        }

        model.setSearchScope(.currentFolder)
        model.stepSearch(1)
        model.openFocusedResult()
        try await waitForSearch()
        guard model.page == nil, model.currentID == inbox, model.selection == [local[1]] else {
            throw LayerError("快速回车没有打开暂存区内第二项")
        }
        model.back()
        try await waitForSearch()
        guard model.page == .search, model.search.word == "场次", model.search.scope == .currentFolder,
            model.search.filter == .text, model.search.archived, model.search.focus == 1,
            model.search.results.map(\.id) == local
        else { throw LayerError("返回搜索时丢失范围、条件或焦点") }
        model.previewResult(old.id)
        model.selectResult(old)
        guard model.page == .search else { throw LayerError("旧结果仍可预览或打开") }

        model.search.word = "仅在外夹"
        model.setSearchScope(.all)
        try await waitForSearch()
        guard model.search.results.first?.folderID == other else { throw LayerError("扩大范围后没有恢复归档结果") }
        model.setSearchScope(.currentFolder)
        model.openFocusedResult()
        try await waitForSearch()
        guard model.page == .search, model.search.results.isEmpty, model.search.focus == 0 else {
            throw LayerError("当前范围无命中时打开了旧结果")
        }
        print("QA search scope passed switching, immediate Return, inbox, archive and search restoration")
    }
}
#endif

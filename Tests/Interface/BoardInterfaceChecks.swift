import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testBoardInterface(captureTo folder: URL? = nil) async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        window.setContentSize(DashboardWindow.standard)
        model.navigate(.board)
        try await Capture.settle(window)

        func snap(_ name: String) async throws {
            guard let folder, let frame = controller.host.superview else { return }
            try await Capture.settle(window)
            try Capture.save(frame, folder, name)
        }

        try require(model.page == .board && model.board.showingWelcome, "First visit should show welcome card")
        try await snap("board-01-welcome")

        model.board.dismissWelcome()
        try await Capture.settle(window)
        try require(!model.board.showingWelcome, "Welcome card should close")
        model.board.panorama = true
        model.board.collectorOpen = true
        try await snap("board-02-canvas-collector")

        model.board.collectorOpen = false
        model.board.openPin("p-ui-1")
        try await snap("board-03-frontend-pin")

        model.board.openPin("p-be-1")
        try await snap("board-04-backend-pin")

        model.board.selectedPinID = nil
        model.board.panorama = false
        model.board.stepDay(-3)
        try await snap("board-05-quiet-day")

        model.board.tab = 1
        try await snap("board-06-archive")
        print("PASS Board UI · welcome, dot-grid canvas, collector, frontend/backend pins, quiet day, archive")
    }
}

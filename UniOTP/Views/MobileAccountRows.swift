#if os(iOS)
import SwiftUI
import SwiftData
import UIKit

/// Use local collection view movement so the row stays inside the list without
/// starting a drag-and-drop session or exposing a transferable account ID.
struct MobileAccountRows: UIViewRepresentable {
    var rows: [OTPAccount]
    let canReorder: Bool
    let copy: (String, OTPAccount) -> Void
    let delete: (OTPAccount) -> Void
    let saveOrder: ([OTPAccount], [OTPAccount]) -> Bool

    @Environment(\.refresh) private var refresh
    @Environment(\.scenePhase) private var phase

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let coordinator = context.coordinator
        var layout = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        layout.leadingSwipeActionsConfigurationProvider = { [weak coordinator] index in
            coordinator?.swipe(at: index, deleting: false)
        }
        layout.trailingSwipeActionsConfigurationProvider = { [weak coordinator] index in
            coordinator?.swipe(at: index, deleting: true)
        }
        let list = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: layout))
        list.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "Account")
        list.dataSource = coordinator
        list.allowsSelection = false
        list.dragInteractionEnabled = false
        list.alwaysBounceVertical = true
        list.clipsToBounds = true

        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.3
        list.addGestureRecognizer(press)

        let control = UIRefreshControl()
        control.addTarget(coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
        list.refreshControl = control
        return list
    }

    func updateUIView(_ list: UICollectionView, context: Context) {
        context.coordinator.update(self, in: list)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource {
        private struct Lift {
            let frame: CGRect
            let grabOffset: CGFloat
            let topMargin: CGFloat
            let bottomMargin: CGFloat
        }

        private var parent: MobileAccountRows
        private var lift: Lift?
        private var edgeScroll: Task<Void, Never>?

        init(_ parent: MobileAccountRows) {
            self.parent = parent
        }

        func update(_ next: MobileAccountRows, in list: UICollectionView) {
            let oldIDs = parent.rows.map(\.persistentModelID)
            let newIDs = next.rows.map(\.persistentModelID)
            if oldIDs != newIDs || !next.canReorder || next.phase != .active {
                finish(in: list, cancelled: true)
            }
            guard oldIDs != newIDs else {
                parent = next
                return
            }
            let difference = newIDs.difference(from: oldIDs).inferringMoves()
            list.performBatchUpdates {
                self.parent = next
                for change in difference {
                    switch change {
                    case let .remove(index, _, destination):
                        let path = IndexPath(item: index, section: 0)
                        if let destination {
                            list.moveItem(at: path, to: IndexPath(item: destination, section: 0))
                        } else {
                            list.deleteItems(at: [path])
                        }
                    case let .insert(index, _, nil):
                        list.insertItems(at: [IndexPath(item: index, section: 0)])
                    case .insert: break // The corresponding removal performed the move.
                    }
                }
            }
        }

        func collectionView(_ list: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.rows.count
        }

        func collectionView(_ list: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let account = parent.rows[indexPath.item]
            let cell = list.dequeueReusableCell(withReuseIdentifier: "Account", for: indexPath)
            cell.contentConfiguration = UIHostingConfiguration { [weak self] in
                AccountRowView(account: account) { [weak self] code in
                    self?.parent.copy(code, account)
                }
            }
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.listCell()
                if state.isReordering {
                    background.backgroundColor = .secondarySystemGroupedBackground
                    background.cornerRadius = 14
                    background.strokeColor = cell.tintColor.withAlphaComponent(0.4)
                    background.strokeWidth = 1
                }
                cell.backgroundConfiguration = background
            }
            return cell
        }

        func collectionView(_ list: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
            parent.canReorder
        }

        func collectionView(_ list: UICollectionView, moveItemAt source: IndexPath, to destination: IndexPath) {
            guard source != destination else { return }
            var reordered = parent.rows
            let account = reordered.remove(at: source.item)
            reordered.insert(account, at: destination.item)
            if parent.saveOrder(parent.rows, reordered) {
                parent.rows = reordered
            } else {
                list.reloadData()
            }
        }

        @objc func press(_ gesture: UILongPressGestureRecognizer) {
            guard let list = gesture.view as? UICollectionView else { return }
            let point = gesture.location(in: list)
            switch gesture.state {
            case .began:
                let last = IndexPath(item: parent.rows.count - 1, section: 0)
                guard parent.canReorder, let index = list.indexPathForItem(at: point),
                      let frame = list.layoutAttributesForItem(at: index)?.frame,
                      let firstFrame = list.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame,
                      let lastFrame = list.layoutAttributesForItem(at: last)?.frame,
                      list.beginInteractiveMovementForItem(at: index) else { return }
                lift = Lift(frame: frame, grabOffset: frame.midY - point.y,
                            topMargin: firstFrame.minY, bottomMargin: list.contentSize.height - lastFrame.maxY)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .changed:
                guard let lift else { return }
                let overshoot = position(lift, in: list, at: point.y)
                if overshoot != 0 && edgeScroll == nil {
                    edgeScroll = Task { [weak self, weak list, weak gesture] in
                        defer { self?.edgeScroll = nil }
                        while !Task.isCancelled, let list, let gesture, let lift = self?.lift {
                            let finger = gesture.location(in: list).y
                            guard let delta = self?.position(lift, in: list, at: finger), delta != 0 else { break }
                            let lower = -list.adjustedContentInset.top
                            let upper = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
                            let y = max(lower, min(upper, list.contentOffset.y + min(8, max(-8, delta))))
                            guard y != list.contentOffset.y else { break }
                            list.contentOffset.y = y
                            try? await Task.sleep(for: .milliseconds(16))
                        }
                    }
                }
            case .ended:
                finish(in: list, cancelled: false)
            case .cancelled, .failed:
                finish(in: list, cancelled: true)
            default: break
            }
        }

        // Keep the row on its vertical track, even when the finger leaves the list.
        private func position(_ lift: Lift, in list: UICollectionView, at fingerY: CGFloat) -> CGFloat {
            let visible = list.bounds.inset(by: list.adjustedContentInset)
            let half = min(lift.frame.height, visible.height) / 2
            let top = max(visible.minY, lift.topMargin) + half
            let bottom = min(visible.maxY, list.contentSize.height - lift.bottomMargin) - half
            let desired = fingerY + lift.grabOffset
            let y = max(top, min(desired, bottom))
            list.updateInteractiveMovementTargetPosition(CGPoint(x: lift.frame.midX, y: y))
            return desired - y
        }

        private func finish(in list: UICollectionView, cancelled: Bool) {
            guard lift != nil else { return }
            edgeScroll?.cancel()
            lift = nil
            if cancelled { list.cancelInteractiveMovement() }
            else { list.endInteractiveMovement() }
        }

        @objc func refresh(_ control: UIRefreshControl) {
            Task {
                await parent.refresh?()
                control.endRefreshing()
            }
        }

        func swipe(at path: IndexPath, deleting: Bool) -> UISwipeActionsConfiguration? {
            guard parent.rows.indices.contains(path.item) else { return nil }
            let account = parent.rows[path.item]
            guard !deleting || account.modelContext != nil || account.vaultSecret != nil else { return nil }
            let title = deleting ? String(localized: "Delete") : String(localized: "Copy Code")
            let action = UIContextualAction(style: deleting ? .destructive : .normal, title: title) {
                [weak self] _, _, complete in
                if deleting { self?.parent.delete(account) }
                else { self?.parent.copy(account.code(), account) }
                complete(true)
            }
            action.image = UIImage(systemName: deleting ? "trash" : "doc.on.doc")
            action.backgroundColor = deleting ? .systemRed : .systemBlue
            let configuration = UISwipeActionsConfiguration(actions: [action])
            configuration.performsFirstActionWithFullSwipe = deleting
            return configuration
        }
    }
}
#endif

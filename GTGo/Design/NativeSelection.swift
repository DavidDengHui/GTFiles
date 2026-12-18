import SwiftUI
import UIKit

// MARK: - Shared models

struct NativeListRowItem: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    var monospacedSubtitle = false
    let symbol: String
    let tint: UIColor
    var showsChevron = false
}

struct NativeMenuAction {
    let title: String
    let systemImage: String
    var destructive = false
    let handler: () -> Void
}

// MARK: - Native list selection (Files-style)

/// Files-app style selectable list backed by UICollectionView list layout.
/// Uses the system multiselect accessory (`.multiselect()`) and native
/// collection-view selection state; dragging inside the leading check column
/// selects a contiguous range with edge auto-scroll, while dragging elsewhere
/// scrolls the native collection view.
struct NativeSelectionListView: UIViewRepresentable {
    let rows: [NativeListRowItem]
    let caption: String
    let accessibilityPrefix: String
    var editing: Bool
    @Binding var selection: Set<String>
    let onOpen: (String) -> Void
    let menuActions: (String) -> [NativeMenuAction]
    var onRefresh: (() async -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> SelectionListContainerView {
        let view = SelectionListContainerView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: SelectionListContainerView, context: Context) {
        context.coordinator.update(parent: self, container: uiView)
    }

    static func dismantleUIView(_ uiView: SelectionListContainerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate, UIGestureRecognizerDelegate {
        private var parent: NativeSelectionListView
        private weak var container: SelectionListContainerView?
        private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
        private var rowsByID: [String: NativeListRowItem] = [:]
        private var orderedIDs: [String] = []
        private var isEditing = false
        private var selectionIDs: Set<String> = []
        private var isDragging = false
        private var dragAnchorIndex: Int?
        private var dragLastIndex: Int?
        private var dragBaseSelection: Set<String> = []
        private var dragViewportPoint: CGPoint = .zero
        private var displayLink: CADisplayLink?
        private let feedback = UISelectionFeedbackGenerator()

        init(parent: NativeSelectionListView) {
            self.parent = parent
        }

        func attach(to container: SelectionListContainerView) {
            self.container = container
            let cv = container.collectionView
            cv.delegate = self

            let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
                guard let self, let row = self.rowsByID[id] else { return }
                self.configure(cell: cell, row: row, id: id)
            }
            dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: cv) { collectionView, indexPath, id in
                collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: id)
            }

            let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
                elementKind: UICollectionView.elementKindSectionHeader
            ) { [weak self] header, _, _ in
                var content = UIListContentConfiguration.plainHeader()
                content.text = self?.parent.caption
                header.contentConfiguration = content
                header.accessories = []
            }
            dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
                collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
            }

            let overwrite = container.stripOverlay
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleStripTap(_:)))
            overwrite.addGestureRecognizer(tap)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleStripPan(_:)))
            pan.maximumNumberOfTouches = 1
            overwrite.addGestureRecognizer(pan)

            let refresh = UIRefreshControl()
            refresh.addTarget(self, action: #selector(handleRefresh(_:)), for: .valueChanged)
            cv.refreshControl = refresh
            applySnapshot(rows: parent.rows, animated: false)
        }

        func detach() {
            displayLink?.invalidate()
            displayLink = nil
        }

        func update(parent: NativeSelectionListView, container: SelectionListContainerView) {
            let editingChanged = isEditing != parent.editing
            self.parent = parent
            container.stripOverlay.isUserInteractionEnabled = parent.editing
            isEditing = parent.editing

            container.collectionView.isEditing = parent.editing
            container.collectionView.allowsSelectionDuringEditing = true
            container.collectionView.allowsMultipleSelectionDuringEditing = true
            container.collectionView.allowsMultipleSelection = parent.editing
            let oldIDs = orderedIDs
            let newIDs = parent.rows.map(\.id)
            let previousRows = orderedIDs.compactMap { rowsByID[$0] }
            let rowContentChanged = previousRows != parent.rows
            if oldIDs != newIDs || rowContentChanged {
                applySnapshot(rows: parent.rows, animated: oldIDs == newIDs && !parent.rows.isEmpty && !oldIDs.isEmpty)
            }

            if editingChanged {
                if !parent.editing {
                    endDrag()
                }
                reconfigureVisibleCells()
            }

            if !isDragging && parent.selection != selectionIDs {
                selectionIDs = parent.selection
                syncVisibleSelection()
            }
            container.collectionView.isMultipleTouchEnabled = false
        }

        private func applySnapshot(rows: [NativeListRowItem], animated: Bool) {
            guard let cv = container?.collectionView else { return }
            rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            orderedIDs = rows.map(\.id)
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(orderedIDs, toSection: 0)
            let existing = Set(dataSource.snapshot().itemIdentifiers)
            let reconfigure = orderedIDs.filter { existing.contains($0) }
            if !reconfigure.isEmpty {
                snapshot.reconfigureItems(reconfigure)
            }
            dataSource.apply(snapshot, animatingDifferences: animated)
            if isEditing || !selectionIDs.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.syncVisibleSelection() }
            }
        }

        private func configure(cell: UICollectionViewListCell, row: NativeListRowItem, id: String) {
            var config = UIListContentConfiguration.subtitleCell()
            config.text = row.title
            config.textProperties.font = UIFont.preferredFont(forTextStyle: .body)
            config.secondaryText = row.subtitle
            config.secondaryTextProperties.font = row.monospacedSubtitle
                ? UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                : UIFont.preferredFont(forTextStyle: .caption1)
            config.secondaryTextProperties.color = .secondaryLabel
            config.image = UIImage(systemName: row.symbol)
            config.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 21, weight: .regular)
            config.imageProperties.tintColor = row.tint
            config.imageToTextPadding = 12
            cell.contentConfiguration = config

            var accessories: [UICellAccessory] = []
            if isEditing {
                accessories.append(.multiselect())
            } else if row.showsChevron {
                accessories.append(.disclosureIndicator())
            }
            cell.accessories = accessories
            cell.accessibilityIdentifier = parent.accessibilityPrefix + id
        }

        private func reconfigureVisibleCells() {
            guard let cv = container?.collectionView else { return }
            let visibleIDs = cv.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
            guard !visibleIDs.isEmpty else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(visibleIDs)
            dataSource.apply(snapshot, animatingDifferences: false)
        }

        private func syncVisibleSelection() {
            guard let cv = container?.collectionView else { return }
            let selected = Set(cv.indexPathsForSelectedItems ?? [])
            for ip in cv.indexPathsForVisibleItems {
                guard let id = dataSource.itemIdentifier(for: ip) else { continue }
                let shouldSelect = selectionIDs.contains(id)
                let isSelected = selected.contains(ip)
                if shouldSelect && !isSelected {
                    cv.selectItem(at: ip, animated: false, scrollPosition: [])
                } else if !shouldSelect && isSelected {
                    cv.deselectItem(at: ip, animated: false)
                }
            }
        }

        private func setSelection(_ newValue: Set<String>) {
            guard newValue != selectionIDs else { return }
            selectionIDs = newValue
            syncVisibleSelection()
            if parent.selection != newValue {
                parent.selection = newValue
            }
        }

        private func toggleRow(at indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
            var next = selectionIDs
            if next.contains(id) { next.remove(id) } else { next.insert(id) }
            setSelection(next)
            feedback.selectionChanged()
        }

        // MARK: UICollectionViewDelegate

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
            let shouldSelect = selectionIDs.contains(id)
            let isSelected = collectionView.indexPathsForSelectedItems?.contains(indexPath) ?? false
            if shouldSelect && !isSelected {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            } else if !shouldSelect && isSelected {
                collectionView.deselectItem(at: indexPath, animated: false)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
            if isEditing {
                var next = selectionIDs
                next.insert(id)
                setSelection(next)
                feedback.selectionChanged()
            } else {
                collectionView.deselectItem(at: indexPath, animated: false)
                parent.onOpen(id)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
            guard isEditing, let id = dataSource.itemIdentifier(for: indexPath) else { return }
            var next = selectionIDs
            next.remove(id)
            setSelection(next)
            feedback.selectionChanged()
        }

        func collectionView(_ collectionView: UICollectionView,
                            contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                            point: CGPoint) -> UIContextMenuConfiguration? {
            guard !isEditing, let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip) else { return nil }
            return makeContextMenu(for: id)
        }

        func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
            guard !isEditing, let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
            return makeContextMenu(for: id)
        }

        private func makeContextMenu(for id: String) -> UIContextMenuConfiguration {
            let actions = parent.menuActions(id)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: actions.map { action in
                    UIAction(
                        title: action.title,
                        image: UIImage(systemName: action.systemImage),
                        attributes: action.destructive ? .destructive : [],
                        handler: { _ in action.handler() }
                    )
                })
            }
        }

        // MARK: Refresh

        @objc private func handleRefresh(_ refresh: UIRefreshControl) {
            guard let onRefresh = parent.onRefresh else { refresh.endRefreshing(); return }
            Task { @MainActor in
                await onRefresh()
                refresh.endRefreshing()
            }
        }

        // MARK: Leading check-column selection drag (Files-style)

        private func viewportPoint(for gesture: UIGestureRecognizer) -> CGPoint {
            guard let container else { return .zero }
            return gesture.location(in: container)
        }

        private func nearestIndexPath(at point: CGPoint) -> IndexPath? {
            guard let cv = container?.collectionView else { return nil }
            if let ip = cv.indexPathForItem(at: point) { return ip }
            var best: (IndexPath, CGFloat)?
            for ip in cv.indexPathsForVisibleItems {
                guard let attrs = cv.layoutAttributesForItem(at: ip) else { continue }
                let dx = max(attrs.frame.minX - point.x, 0, point.x - attrs.frame.maxX)
                let dy = max(attrs.frame.minY - point.y, 0, point.y - attrs.frame.maxY)
                let dist = dx * dx + dy * dy
                if best == nil || dist < best!.1 {
                    best = (ip, dist)
                }
            }
            return best?.0
        }

        private func indexPath(atViewportPoint point: CGPoint) -> IndexPath? {
            guard let container else { return nil }
            let inCollection = container.convert(point, to: container.collectionView)
            return nearestIndexPath(at: inCollection)
        }

        @objc private func handleStripTap(_ gesture: UITapGestureRecognizer) {
            guard isEditing, let ip = indexPath(atViewportPoint: viewportPoint(for: gesture)) else { return }
            toggleRow(at: ip)
        }

        @objc private func handleStripPan(_ gesture: UIPanGestureRecognizer) {
            guard isEditing else { return }
            let point = viewportPoint(for: gesture)
            switch gesture.state {
            case .began:
                guard let ip = indexPath(atViewportPoint: point) else { return }
                endDrag()
                isDragging = true
                dragAnchorIndex = ip.item
                dragLastIndex = nil
                dragBaseSelection = selectionIDs
                dragViewportPoint = point
                applyDragRange(anchor: ip.item, current: ip.item)
                startDisplayLink()
            case .changed:
                dragViewportPoint = point
                if let ip = indexPath(atViewportPoint: point) {
                    applyDragRange(anchor: dragAnchorIndex ?? ip.item, current: ip.item)
                }
            case .ended, .cancelled, .failed:
                endDrag()
                syncVisibleSelection()
                feedback.selectionChanged()
            default:
                break
            }
        }

        private func applyDragRange(anchor: Int, current: Int) {
            guard anchor >= 0, current >= 0, anchor < orderedIDs.count, current < orderedIDs.count else { return }
            guard dragLastIndex != current else { return }
            dragLastIndex = current
            let lo = min(anchor, current)
            let hi = max(anchor, current)
            var next = dragBaseSelection
            for id in orderedIDs[lo...hi] {
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
            }
            setSelection(next)
            feedback.selectionChanged()
        }

        private func startDisplayLink() {
            displayLink?.invalidate()
            let link = CADisplayLink(target: self, selector: #selector(handleDisplayTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func handleDisplayTick() {
            guard isDragging, let container else { return }
            let cv = container.collectionView
            let viewportHeight = container.bounds.height
            guard viewportHeight > 0 else { return }
            let edge: CGFloat = 72
            let y = dragViewportPoint.y
            var delta: CGFloat = 0
            if y > viewportHeight - edge {
                delta = min(1, (y - (viewportHeight - edge)) / edge) * 14
            } else if y < edge {
                delta = -min(1, (edge - y) / edge) * 14
            }
            guard abs(delta) > 0.05 else { return }
            let minY = -cv.adjustedContentInset.top
            let maxY = max(minY, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
            let newY = min(max(cv.contentOffset.y + delta, minY), maxY)
            guard newY != cv.contentOffset.y else { return }
            cv.contentOffset.y = newY
            if let ip = indexPath(atViewportPoint: dragViewportPoint) {
                applyDragRange(anchor: dragAnchorIndex ?? ip.item, current: ip.item)
            }
        }

        private func endDrag() {
            stopDisplayLink()
            isDragging = false
            dragAnchorIndex = nil
            dragLastIndex = nil
            dragBaseSelection = []
        }
    }
}

final class SelectionListContainerView: UIView {
    let collectionView: UICollectionView
    let stripOverlay = UIView()

    override init(frame: CGRect) {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.headerMode = .supplementary
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        collectionView.backgroundColor = .systemBackground
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        stripOverlay.translatesAutoresizingMaskIntoConstraints = false
        stripOverlay.backgroundColor = .clear
        stripOverlay.isUserInteractionEnabled = false
        addSubview(collectionView)
        addSubview(stripOverlay)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stripOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            stripOverlay.topAnchor.constraint(equalTo: topAnchor),
            stripOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            stripOverlay.widthAnchor.constraint(equalToConstant: 52),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Native album grid selection (Photos-style)

struct NativeMediaGridView: UIViewRepresentable {
    let items: [FileEntry]
    let editing: Bool
    let accessibilityPrefix: String
    @Binding var selection: Set<String>
    let onOpen: (FileEntry) -> Void
    let menuActions: (FileEntry) -> [NativeMenuAction]
    let thumbnail: (FileEntry) async -> UIImage?
    var onRefresh: (() async -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> SelectionGridContainerView {
        let view = SelectionGridContainerView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: SelectionGridContainerView, context: Context) {
        context.coordinator.update(parent: self, container: uiView)
    }

    static func dismantleUIView(_ uiView: SelectionGridContainerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate, UIGestureRecognizerDelegate {
        private var parent: NativeMediaGridView
        private weak var container: SelectionGridContainerView?
        private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
        private var itemsByID: [String: FileEntry] = [:]
        private var orderedIDs: [String] = []
        private var isEditing = false
        private var selectionIDs: Set<String> = []
        private var isDragging = false
        private var dragAnchorIndex: Int?
        private var dragLastIndex: Int?
        private var dragBaseSelection: Set<String> = []
        private var dragViewportPoint: CGPoint = .zero
        private var displayLink: CADisplayLink?
        private let feedback = UISelectionFeedbackGenerator()
        private var selectionPan: UIPanGestureRecognizer!

        init(parent: NativeMediaGridView) {
            self.parent = parent
        }

        func attach(to container: SelectionGridContainerView) {
            self.container = container
            let cv = container.collectionView
            cv.delegate = self

            let cellRegistration = UICollectionView.CellRegistration<MediaGridCell, String> { [weak self] cell, _, id in
                guard let self, let entry = self.itemsByID[id] else { return }
                cell.accessibilityIdentifier = self.parent.accessibilityPrefix + id
                cell.configure(entry: entry, selected: self.selectionIDs.contains(id), editing: self.isEditing) { [weak self] entry in
                    await self?.parent.thumbnail(entry)
                }
            }
            dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: cv) { collectionView, indexPath, id in
                collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: id)
            }

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleGridPan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            cv.addGestureRecognizer(pan)
            selectionPan = pan

            let refresh = UIRefreshControl()
            refresh.addTarget(self, action: #selector(handleRefresh(_:)), for: .valueChanged)
            cv.refreshControl = refresh
            applySnapshot(items: parent.items, animated: false)
        }

        func detach() {
            displayLink?.invalidate()
            displayLink = nil
        }

        func update(parent: NativeMediaGridView, container: SelectionGridContainerView) {
            let editingChanged = isEditing != parent.editing
            self.parent = parent
            isEditing = parent.editing
            container.collectionView.allowsMultipleSelection = parent.editing
            container.collectionView.allowsSelection = true
            selectionPan.isEnabled = parent.editing

            let oldIDs = orderedIDs
            let newIDs = parent.items.map(\.id)
            let previous = orderedIDs.compactMap { itemsByID[$0] }
            if oldIDs != newIDs || previous != parent.items {
                applySnapshot(items: parent.items, animated: oldIDs == newIDs && !oldIDs.isEmpty)
            }
            if editingChanged {
                if !parent.editing { endDrag() }
                reconfigureVisibleCells()
            }
            if !isDragging && parent.selection != selectionIDs {
                selectionIDs = parent.selection
                syncVisibleSelection()
            }
        }

        private func applySnapshot(items: [FileEntry], animated: Bool) {
            itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            orderedIDs = items.map(\.id)
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(orderedIDs, toSection: 0)
            let existing = Set(dataSource.snapshot().itemIdentifiers)
            let reconfigure = orderedIDs.filter { existing.contains($0) }
            if !reconfigure.isEmpty {
                snapshot.reconfigureItems(reconfigure)
            }
            dataSource.apply(snapshot, animatingDifferences: animated)
            DispatchQueue.main.async { [weak self] in self?.syncVisibleSelection() }
        }

        private func reconfigureVisibleCells() {
            guard let cv = container?.collectionView else { return }
            let visibleIDs = cv.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
            guard !visibleIDs.isEmpty else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(visibleIDs)
            dataSource.apply(snapshot, animatingDifferences: false)
        }

        private func syncVisibleSelection() {
            guard let cv = container?.collectionView else { return }
            let selected = Set(cv.indexPathsForSelectedItems ?? [])
            for ip in cv.indexPathsForVisibleItems {
                guard let id = dataSource.itemIdentifier(for: ip) else { continue }
                let shouldSelect = selectionIDs.contains(id)
                let isSelected = selected.contains(ip)
                if shouldSelect && !isSelected {
                    cv.selectItem(at: ip, animated: false, scrollPosition: [])
                } else if !shouldSelect && isSelected {
                    cv.deselectItem(at: ip, animated: false)
                }
                if let cell = cv.cellForItem(at: ip) as? MediaGridCell {
                    cell.setSelectionState(selected: shouldSelect, editing: isEditing)
                }
            }
        }

        private func setSelection(_ newValue: Set<String>) {
            guard newValue != selectionIDs else { return }
            selectionIDs = newValue
            syncVisibleSelection()
            if parent.selection != newValue {
                parent.selection = newValue
            }
        }

        // MARK: Delegate

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
            let isSelected = selectionIDs.contains(id)
            if let gridCell = cell as? MediaGridCell {
                gridCell.setSelectionState(selected: isSelected, editing: isEditing)
            }
            let internallySelected = collectionView.indexPathsForSelectedItems?.contains(indexPath) ?? false
            if isSelected, !internallySelected {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            } else if !isSelected, internallySelected {
                collectionView.deselectItem(at: indexPath, animated: false)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            guard let id = dataSource.itemIdentifier(for: indexPath), let entry = itemsByID[id] else { return }
            if isEditing {
                var next = selectionIDs
                next.insert(id)
                setSelection(next)
                feedback.selectionChanged()
            } else {
                collectionView.deselectItem(at: indexPath, animated: false)
                parent.onOpen(entry)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
            guard isEditing, let id = dataSource.itemIdentifier(for: indexPath) else { return }
            var next = selectionIDs
            next.remove(id)
            setSelection(next)
            feedback.selectionChanged()
        }

        func collectionView(_ collectionView: UICollectionView,
                            contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                            point: CGPoint) -> UIContextMenuConfiguration? {
            guard !isEditing, let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip), let entry = itemsByID[id] else { return nil }
            return makeContextMenu(for: entry)
        }

        func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
            guard !isEditing, let id = dataSource.itemIdentifier(for: indexPath), let entry = itemsByID[id] else { return nil }
            return makeContextMenu(for: entry)
        }

        private func makeContextMenu(for entry: FileEntry) -> UIContextMenuConfiguration {
            let actions = parent.menuActions(entry)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: actions.map { action in
                    UIAction(
                        title: action.title,
                        image: UIImage(systemName: action.systemImage),
                        attributes: action.destructive ? .destructive : [],
                        handler: { _ in action.handler() }
                    )
                })
            }
        }

        @objc private func handleRefresh(_ refresh: UIRefreshControl) {
            guard let onRefresh = parent.onRefresh else { refresh.endRefreshing(); return }
            Task { @MainActor in
                await onRefresh()
                refresh.endRefreshing()
            }
        }

        // MARK: Photos-style horizontal drag selection

        private func viewportPoint(for gesture: UIGestureRecognizer) -> CGPoint {
            guard let container else { return .zero }
            return gesture.location(in: container)
        }

        private func nearestIndexPath(at point: CGPoint) -> IndexPath? {
            guard let cv = container?.collectionView else { return nil }
            if let ip = cv.indexPathForItem(at: point) { return ip }
            var best: (IndexPath, CGFloat)?
            for ip in cv.indexPathsForVisibleItems {
                guard let attrs = cv.layoutAttributesForItem(at: ip) else { continue }
                let dx = max(attrs.frame.minX - point.x, 0, point.x - attrs.frame.maxX)
                let dy = max(attrs.frame.minY - point.y, 0, point.y - attrs.frame.maxY)
                let dist = dx * dx + dy * dy
                if best == nil || dist < best!.1 {
                    best = (ip, dist)
                }
            }
            return best?.0
        }

        private func indexPath(atViewportPoint point: CGPoint) -> IndexPath? {
            guard let container else { return nil }
            let inCollection = container.convert(point, to: container.collectionView)
            return nearestIndexPath(at: inCollection)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === selectionPan, isEditing, let cv = container?.collectionView else { return false }
            let velocity = selectionPan.velocity(in: cv)
            return abs(velocity.x) > abs(velocity.y) * 1.15
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        @objc private func handleGridPan(_ gesture: UIPanGestureRecognizer) {
            guard isEditing else { return }
            let point = viewportPoint(for: gesture)
            switch gesture.state {
            case .began:
                guard let ip = indexPath(atViewportPoint: point) else { return }
                endDrag()
                isDragging = true
                dragAnchorIndex = ip.item
                dragLastIndex = nil
                dragBaseSelection = selectionIDs
                dragViewportPoint = point
                applyDragRange(anchor: ip.item, current: ip.item)
                startDisplayLink()
            case .changed:
                dragViewportPoint = point
                if let ip = indexPath(atViewportPoint: point) {
                    applyDragRange(anchor: dragAnchorIndex ?? ip.item, current: ip.item)
                }
            case .ended, .cancelled, .failed:
                endDrag()
                syncVisibleSelection()
                feedback.selectionChanged()
            default:
                break
            }
        }

        private func applyDragRange(anchor: Int, current: Int) {
            guard anchor >= 0, current >= 0, anchor < orderedIDs.count, current < orderedIDs.count else { return }
            guard dragLastIndex != current else { return }
            dragLastIndex = current
            let lo = min(anchor, current)
            let hi = max(anchor, current)
            var next = dragBaseSelection
            for id in orderedIDs[lo...hi] {
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
            }
            setSelection(next)
            feedback.selectionChanged()
        }

        private func startDisplayLink() {
            displayLink?.invalidate()
            let link = CADisplayLink(target: self, selector: #selector(handleDisplayTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func handleDisplayTick() {
            guard isDragging, let container else { return }
            let cv = container.collectionView
            let viewportHeight = container.bounds.height
            guard viewportHeight > 0 else { return }
            let edge: CGFloat = 72
            let y = dragViewportPoint.y
            var delta: CGFloat = 0
            if y > viewportHeight - edge {
                delta = min(1, (y - (viewportHeight - edge)) / edge) * 14
            } else if y < edge {
                delta = -min(1, (edge - y) / edge) * 14
            }
            guard abs(delta) > 0.05 else { return }
            let minY = -cv.adjustedContentInset.top
            let maxY = max(minY, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
            let newY = min(max(cv.contentOffset.y + delta, minY), maxY)
            guard newY != cv.contentOffset.y else { return }
            cv.contentOffset.y = newY
            if let ip = indexPath(atViewportPoint: dragViewportPoint) {
                applyDragRange(anchor: dragAnchorIndex ?? ip.item, current: ip.item)
            }
        }

        private func endDrag() {
            stopDisplayLink()
            isDragging = false
            dragAnchorIndex = nil
            dragLastIndex = nil
            dragBaseSelection = []
        }
    }
}

final class SelectionGridContainerView: UIView {
    let collectionView: UICollectionView

    override init(frame: CGRect) {
        let layout = MediaGridFlowLayout()
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        collectionView.backgroundColor = .systemBackground
        collectionView.alwaysBounceVertical = true
        collectionView.allowsMultipleSelection = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class MediaGridFlowLayout: UICollectionViewFlowLayout {
    private let spacing: CGFloat = 2
    private var lastWidth: CGFloat = 0

    override func prepare() {
        super.prepare()
        minimumInteritemSpacing = spacing
        minimumLineSpacing = spacing
        sectionInset = .zero
        guard let collectionView else { return }
        let width = collectionView.bounds.width
        guard width > 0 else { return }
        let columns = max(3, Int(width / 120))
        let item = floor((width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        itemSize = CGSize(width: item, height: item)
        lastWidth = width
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - lastWidth) > 0.5 || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

final class MediaGridCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let badgeView = UIImageView()
    private let videoView = UIImageView()
    private var loadToken: UUID?
    private var entry: FileEntry?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemFill
        contentView.clipsToBounds = true

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        contentView.addSubview(imageView)

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.contentMode = .scaleAspectFit
        badgeView.layer.shadowColor = UIColor.black.cgColor
        badgeView.layer.shadowOpacity = 0.35
        badgeView.layer.shadowRadius = 2
        badgeView.layer.shadowOffset = CGSize(width: 0, height: 1)
        contentView.addSubview(badgeView)

        videoView.translatesAutoresizingMaskIntoConstraints = false
        videoView.image = UIImage(systemName: "play.circle.fill")
        videoView.tintColor = .white
        videoView.contentMode = .scaleAspectFit
        videoView.layer.shadowColor = UIColor.black.cgColor
        videoView.layer.shadowOpacity = 0.5
        videoView.layer.shadowRadius = 3
        videoView.layer.shadowOffset = CGSize(width: 0, height: 1)
        contentView.addSubview(videoView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            badgeView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            badgeView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            badgeView.widthAnchor.constraint(equalToConstant: 24),
            badgeView.heightAnchor.constraint(equalToConstant: 24),
            videoView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            videoView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            videoView.widthAnchor.constraint(equalToConstant: 18),
            videoView.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadToken = nil
        imageView.image = nil
        entry = nil
        badgeView.isHidden = true
        videoView.isHidden = true
    }

    func setSelectionState(selected: Bool, editing: Bool) {
        badgeView.isHidden = !editing
        guard editing else { return }
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        if selected {
            badgeView.preferredSymbolConfiguration = config.applying(UIImage.SymbolConfiguration(paletteColors: [.white, UIColor(Theme.accent)]))
            badgeView.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: badgeView.preferredSymbolConfiguration)
        } else {
            badgeView.preferredSymbolConfiguration = config
            badgeView.tintColor = .white
            badgeView.image = UIImage(systemName: "circle", withConfiguration: config)
        }
    }

    func configure(entry: FileEntry, selected: Bool, editing: Bool, thumbnail: @escaping (FileEntry) async -> UIImage?) {
        self.entry = entry
        setSelectionState(selected: selected, editing: editing)
        videoView.isHidden = !AppModel.isVideo(entry)
        let token = UUID()
        loadToken = token
        let target = entry
        Task { @MainActor [weak self] in
            let image = await thumbnail(target)
            guard let self, self.loadToken == token else { return }
            self.imageView.image = image
        }
    }
}

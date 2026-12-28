import SwiftUI
import UIKit

/// The import grid: a UICollectionView (smooth with thousands of items), grouped by day / month /
/// year with section headers, pinch to change the thumbnail size, tap to select or open, drag across
/// cells to select a range while selecting.
struct ImportGridView: UIViewControllerRepresentable {
    let model: ImporterModel
    /// Scrolls with the grid, above it (the status and the counts): the screen has one scroll view.
    var header: AnyView? = nil
    /// Changes when the header must be rebuilt (it observes the model by itself otherwise).
    var headerKey: Int = 0
    /// Called when an item is tapped outside selection mode.
    let onOpen: (String) -> Void

    func makeUIViewController(context: Context) -> ImportGridController {
        let controller = ImportGridController()
        controller.model = model
        controller.onOpen = onOpen
        controller.header = header
        controller.headerKey = headerKey
        return controller
    }

    func updateUIViewController(_ controller: ImportGridController, context: Context) {
        controller.onOpen = onOpen
        controller.setHeader(header, key: headerKey)
        // Reading these registers observation, so SwiftUI calls this again when they change.
        let content = model.contentVersion
        let selection = model.selectionVersion
        let zoom = model.zoomLevel
        let selecting = model.isSelecting
        let reasons = model.importedReasons.count
        controller.sync(contentVersion: content, selectionVersion: selection, zoom: zoom,
                        selecting: selecting, reasonsCount: reasons, focused: model.focusedID)
    }
}

final class ImportGridController: UIViewController, UICollectionViewDelegate, UIGestureRecognizerDelegate {
    weak var model: ImporterModel?
    var onOpen: ((String) -> Void)?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private var appliedContent = -1
    private var appliedZoom = -1
    private var appliedSelection = -1
    private var appliedSelecting = false
    private var appliedReasons = -1
    private var appliedFocused: String?
    private var pinchStartZoom = 0
    private var dragAnchor: Int?
    private var dragSelects = true
    private var dragBase: Set<String> = []

    // The header above the grid (SwiftUI). It sizes itself (UIHostingConfiguration), and SwiftUI also
    // reports its ideal height whenever it changes (Details opened, a longer status, another text
    // size): the layout is then rebuilt with that height, so the header is never cut off.
    static let topHeaderKind = "import-top-header"
    var header: AnyView?
    var headerKey = 0
    private weak var topHeaderCell: UICollectionViewCell?
    private var topHeaderHeight: CGFloat = 120
    private var heightUpdateScheduled = false
    /// The person has scrolled the grid (else it stays at the top, where the status is).
    private var userScrolled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout(zoom: model?.zoomLevel ?? 1))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemBackground
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        // Cells and the header above the grid resize when their SwiftUI content changes.
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        view.addSubview(collectionView)

        let cellRegistration = UICollectionView.CellRegistration<ImportGridCell, String> { [weak self] cell, _, id in
            self?.configure(cell, id: id)
        }
        let topRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: ImportGridController.topHeaderKind) { [weak self] cell, _, _ in
            self?.configureTopHeader(cell)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<ImportGridHeader>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, indexPath in
            guard let self, let model = self.model,
                  let sectionID = self.dataSource.sectionIdentifier(for: indexPath.section),
                  let section = model.sections.first(where: { $0.id == sectionID }) else { return }
            header.configure(title: ImportSections.title(for: section),
                             count: section.itemIDs.count,
                             allSelected: Set(section.itemIDs).isSubset(of: model.selection),
                             selecting: model.isSelecting) { [weak self] in
                MainActor.assumeIsolated {
                    self?.model?.selectSection(sectionID)
                }
            }
        }
        dataSource = UICollectionViewDiffableDataSource<String, String>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == ImportGridController.topHeaderKind {
                return collectionView.dequeueConfiguredReusableSupplementary(using: topRegistration, for: indexPath)
            }
            return collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        collectionView.addGestureRecognizer(pinch)
        // Pinch is not the only way to change the size: VoiceOver and Switch Control get actions.
        collectionView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Larger thumbnails") { [weak self] _ in MainActor.assumeIsolated { self?.stepZoom(-1) ?? false } },
            UIAccessibilityCustomAction(name: "Smaller thumbnails") { [weak self] _ in MainActor.assumeIsolated { self?.stepZoom(1) ?? false } }
        ]
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        collectionView.addGestureRecognizer(pan)
        if let model {
            sync(contentVersion: model.contentVersion, selectionVersion: model.selectionVersion, zoom: model.zoomLevel,
                 selecting: model.isSelecting, reasonsCount: model.importedReasons.count, focused: model.focusedID)
        }
    }

    private func makeLayout(zoom: Int) -> UICollectionViewLayout {
        let sizes = ImportSections.zoomSizes
        let target = sizes[max(0, min(sizes.count - 1, zoom))]
        let showHeaders = true
        return UICollectionViewCompositionalLayout(sectionProvider: { _, environment in
            let width = environment.container.effectiveContentSize.width
            let columns = max(2, Int(width / CGFloat(target)))
            let spacing: CGFloat = columns > 12 ? 1 : 2
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                                                                                 heightDimension: .fractionalWidth(1.0 / CGFloat(columns))))
            item.contentInsets = NSDirectionalEdgeInsets(top: spacing / 2, leading: spacing / 2, bottom: spacing / 2, trailing: spacing / 2)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                                                                              heightDimension: .fractionalWidth(1.0 / CGFloat(columns))),
                                                           subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            if showHeaders {
                let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)),
                                                                         elementKind: UICollectionView.elementKindSectionHeader,
                                                                         alignment: .top)
                header.pinToVisibleBounds = true
                section.boundarySupplementaryItems = [header]
            }
            return section
        }, configuration: layoutConfiguration())
    }

    private func layoutConfiguration() -> UICollectionViewCompositionalLayoutConfiguration {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        if header != nil {
            let top = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(max(44, topHeaderHeight))),
                elementKind: ImportGridController.topHeaderKind, alignment: .top)
            configuration.boundarySupplementaryItems = [top]
        }
        return configuration
    }

    // MARK: Header above the grid

    func setHeader(_ newHeader: AnyView?, key: Int) {
        let hadHeader = header != nil
        header = newHeader
        guard isViewLoaded else { return }
        if hadHeader != (newHeader != nil) {
            rebuildLayout()
        }
        if key != headerKey {
            headerKey = key
            if let cell = topHeaderCell { configureTopHeader(cell) }
        }
    }

    private func configureTopHeader(_ cell: UICollectionViewCell) {
        topHeaderCell = cell
        guard let header else {
            cell.contentConfiguration = nil
            return
        }
        let report: (CGFloat) -> Void = { [weak self] height in
            MainActor.assumeIsolated { self?.topHeaderMeasured(height) }
        }
        cell.contentConfiguration = UIHostingConfiguration {
            header
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { report(proxy.size.height) }
                        .onChange(of: proxy.size.height) { _, height in report(height) }
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .margins(.all, 0)
        cell.backgroundConfiguration = UIBackgroundConfiguration.clear()
    }

    /// The header's ideal height changed (more text, a larger text size, Details opened): the layout
    /// gets exactly that height.
    private func topHeaderMeasured(_ height: CGFloat) {
        let rounded = ceil(height)
        guard abs(rounded - topHeaderHeight) > 0.5 else { return }
        topHeaderHeight = rounded
        guard !heightUpdateScheduled else { return }
        heightUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.heightUpdateScheduled = false
            self.rebuildLayout()
        }
    }

    /// A new layout (not only an invalidation): every size, the header's included, is worked out again.
    private func rebuildLayout() {
        guard isViewLoaded else { return }
        let zoom = appliedZoom >= 0 ? appliedZoom : (model?.zoomLevel ?? 1)
        let top = -collectionView.adjustedContentInset.top
        let atTop = !userScrolled || collectionView.contentOffset.y <= top + 1
        UIView.performWithoutAnimation {
            collectionView.setCollectionViewLayout(makeLayout(zoom: zoom), animated: false)
            collectionView.layoutIfNeeded()
            // A new layout keeps the first photo in place; at the top, the status stays in view.
            if atTop {
                collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -collectionView.adjustedContentInset.top), animated: false)
            }
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        userScrolled = true
    }

    func sync(contentVersion: Int, selectionVersion: Int, zoom: Int, selecting: Bool, reasonsCount: Int, focused: String?) {
        guard isViewLoaded, let model else { return }
        if zoom != appliedZoom {
            appliedZoom = zoom
            collectionView.setCollectionViewLayout(makeLayout(zoom: zoom), animated: appliedContent >= 0 && !UIAccessibility.isReduceMotionEnabled)
        }
        if contentVersion != appliedContent {
            appliedContent = contentVersion
            var snapshot = NSDiffableDataSourceSnapshot<String, String>()
            for section in model.sections {
                snapshot.appendSections([section.id])
                snapshot.appendItems(section.itemIDs, toSection: section.id)
            }
            if #available(iOS 15.0, *) {
                dataSource.applySnapshotUsingReloadData(snapshot)
            } else {
                dataSource.apply(snapshot, animatingDifferences: false)
            }
        } else if selectionVersion != appliedSelection || selecting != appliedSelecting || reasonsCount != appliedReasons || focused != appliedFocused {
            refreshVisibleCells()
        }
        appliedSelection = selectionVersion
        appliedSelecting = selecting
        appliedReasons = reasonsCount
        appliedFocused = focused
    }

    private func refreshVisibleCells() {
        for indexPath in collectionView.indexPathsForVisibleItems {
            if let id = dataSource.itemIdentifier(for: indexPath), let cell = collectionView.cellForItem(at: indexPath) as? ImportGridCell {
                configure(cell, id: id, reloadImage: false)
            }
        }
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImportGridHeader,
                  let sectionID = dataSource.sectionIdentifier(for: indexPath.section),
                  let section = model?.sections.first(where: { $0.id == sectionID }) else { continue }
            header.setAllSelected(Set(section.itemIDs).isSubset(of: model?.selection ?? []))
            header.setSelecting(model?.isSelecting ?? false)
        }
    }

    private func configure(_ cell: ImportGridCell, id: String, reloadImage: Bool = true) {
        guard let model, let item = model.item(id) else { return }
        let reason = model.importedReasons[id]
        cell.apply(item: item,
                   selected: model.selection.contains(id),
                   selecting: model.isSelecting,
                   imported: reason,
                   status: model.scanStatus(for: id),
                   fieldJPEG: model.fieldJPEGIDs.contains(id),
                   focused: model.focusedID == id,
                   compact: (model.zoomLevel) >= 3)
        guard reloadImage else { return }
        let size = model.zoomLevel <= 1 ? 360 : 200
        if let cached = model.thumbnails.cached(item, size: size) {
            cell.setImage(cached, for: id)
            return
        }
        cell.setImage(nil, for: id)
        cell.loadTask?.cancel()
        let loader = model.thumbnails
        cell.loadTask = Task { @MainActor [weak cell] in
            let image = await loader.image(for: item, size: size)
            guard !Task.isCancelled else { return }
            cell?.setImage(image, for: id)
        }
    }

    // MARK: Taps

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let id = dataSource.itemIdentifier(for: indexPath), let model else { return }
        if model.isSelecting {
            model.toggle(id)
        } else {
            onOpen?(id)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ImportGridCell)?.loadTask?.cancel()
    }

    // MARK: Pinch

    /// One zoom step (negative: larger thumbnails). Returns whether it changed.
    private func stepZoom(_ delta: Int) -> Bool {
        guard let model else { return false }
        let level = max(0, min(ImportSections.zoomSizes.count - 1, model.zoomLevel + delta))
        guard level != model.zoomLevel else { return false }
        model.zoomLevel = level
        return true
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        guard let model else { return }
        switch pinch.state {
        case .began:
            pinchStartZoom = model.zoomLevel
        case .changed, .ended:
            // Spread fingers = bigger thumbnails (lower level); one level per ~1.5x.
            let steps = Int((log2(max(pinch.scale, 0.01)) / 0.6).rounded(.towardZero))
            let level = max(0, min(ImportSections.zoomSizes.count - 1, pinchStartZoom - steps))
            if level != model.zoomLevel { model.zoomLevel = level }
        default:
            break
        }
    }

    // MARK: Drag to select

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, model?.isSelecting == true else {
            return !(gestureRecognizer is UIPanGestureRecognizer)
        }
        let velocity = pan.velocity(in: collectionView)
        return abs(velocity.x) > abs(velocity.y)
    }

    private var flatIDs: [String] { dataSource.snapshot().itemIdentifiers }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let model else { return }
        let location = pan.location(in: collectionView)
        let ids = flatIDs
        switch pan.state {
        case .began:
            guard let indexPath = collectionView.indexPathForItem(at: location),
                  let id = dataSource.itemIdentifier(for: indexPath),
                  let index = ids.firstIndex(of: id) else { return }
            dragAnchor = index
            dragSelects = !model.selection.contains(id)
            dragBase = model.selection
            applyDrag(to: index, ids: ids)
        case .changed:
            autoscroll(for: pan)
            guard dragAnchor != nil, let indexPath = collectionView.indexPathForItem(at: location),
                  let id = dataSource.itemIdentifier(for: indexPath),
                  let index = ids.firstIndex(of: id) else { return }
            applyDrag(to: index, ids: ids)
        default:
            dragAnchor = nil
        }
    }

    private func applyDrag(to index: Int, ids: [String]) {
        // The list can shrink while the finger is down (a filter or an import finishing): the anchor is held
        // inside the current list, as an index past its end stops the app.
        guard let saved = dragAnchor, let model, ids.indices.contains(index) else { return }
        let anchor = min(saved, ids.count - 1)
        let range = ids[min(anchor, index)...max(anchor, index)]
        var selection = dragBase
        if dragSelects { selection.formUnion(range) } else { selection.subtract(range) }
        model.setSelection(selection)
    }

    private func autoscroll(for pan: UIPanGestureRecognizer) {
        let point = pan.location(in: view)
        let edge: CGFloat = 60
        var offset = collectionView.contentOffset
        if point.y < edge {
            offset.y = max(-collectionView.adjustedContentInset.top, offset.y - 20)
        } else if point.y > view.bounds.height - edge {
            let maxY = collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom
            offset.y = min(max(maxY, 0), offset.y + 20)
        } else {
            return
        }
        collectionView.setContentOffset(offset, animated: false)
    }
}

final class ImportGridCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let badge = UILabel()
    private let check = UIImageView()
    private let importedMark = UIImageView()
    private let newDot = UIView()
    private let dim = UIView()
    private var representedID: String?
    var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemBackground
        contentView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        badge.font = UIFont.preferredFont(forTextStyle: .caption2).withBold()
        badge.adjustsFontForContentSizeCategory = true
        badge.maximumContentSizeCategory = .accessibilityMedium
        badge.textColor = .white
        badge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        badge.layer.cornerRadius = 3
        badge.clipsToBounds = true
        badge.textAlignment = .center
        check.tintColor = .white
        importedMark.tintColor = .white
        importedMark.contentMode = .scaleAspectFit
        importedMark.layer.shadowColor = UIColor.black.cgColor
        importedMark.layer.shadowOpacity = 0.4
        importedMark.layer.shadowRadius = 2
        importedMark.layer.shadowOffset = .zero
        check.layer.shadowColor = UIColor.black.cgColor
        check.layer.shadowOpacity = 0.35
        check.layer.shadowRadius = 2
        check.layer.shadowOffset = .zero
        newDot.backgroundColor = .tintColor
        newDot.layer.cornerRadius = 4
        newDot.layer.borderColor = UIColor.white.cgColor
        newDot.layer.borderWidth = 1
        for subview in [imageView, dim, badge, check, importedMark, newDot] {
            contentView.addSubview(subview)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
        dim.frame = contentView.bounds
        let size = badge.intrinsicContentSize
        badge.frame = CGRect(x: 3, y: contentView.bounds.height - size.height - 5, width: size.width + 6, height: size.height + 2)
        check.frame = CGRect(x: contentView.bounds.width - 24, y: contentView.bounds.height - 24, width: 20, height: 20)
        importedMark.frame = CGRect(x: contentView.bounds.width - 22, y: 5, width: 17, height: 17)
        newDot.frame = CGRect(x: contentView.bounds.width - 14, y: 6, width: 8, height: 8)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        imageView.image = nil
    }

    func setImage(_ image: UIImage?, for id: String) {
        guard representedID == id else { return }
        imageView.image = image
    }

    func apply(item: ImportItem, selected: Bool, selecting: Bool, imported: ImportedReason?, status: ImportScanStatus,
               fieldJPEG: Bool, focused: Bool, compact: Bool) {
        representedID = item.id
        var label = ""
        if !compact {
            switch item.kind {
            case .raw: label = item.ext.uppercased()
            case .video: label = "VIDEO"
            case .photo: label = item.isJPEG ? "" : item.ext.uppercased()
            }
        }
        badge.text = label.isEmpty ? nil : " \(label) "
        badge.isHidden = label.isEmpty
        // The section says the state (New / Already in Photos / Imported Before), so a cell needs no
        // mark in the common case. Only "still checking" and "its JPEG is already in Photos" get one,
        // and neither looks like the selection checkmark.
        dim.isHidden = imported == nil && status != .rejectedEarlier && !(selecting && selected)
        newDot.isHidden = true
        switch status {
        case .checking:
            importedMark.isHidden = false
            importedMark.image = UIImage(systemName: "hourglass.circle.fill")
        case .new:
            importedMark.isHidden = !fieldJPEG
            importedMark.image = UIImage(systemName: "link.circle.fill")
        case .inLibrary, .importedByApp:
            importedMark.isHidden = true
        case .rejectedEarlier:
            // Its own section says it; the mark tells it apart when sections are mixed in a selection.
            importedMark.isHidden = false
            importedMark.image = UIImage(systemName: "hand.thumbsdown.circle.fill")
        }
        check.isHidden = !selecting || compact && !selected
        check.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.tintColor = selected ? .tintColor : .white
        contentView.layer.borderWidth = focused ? 3 : 0
        contentView.layer.borderColor = UIColor.tintColor.cgColor
        var spoken = item.filename + ", " + (imported?.label ?? status.label)
        if fieldJPEG && imported == nil { spoken += ", its JPEG is already in Photos" }
        // Selected is a trait (VoiceOver says it in its own way), not part of the name.
        accessibilityLabel = spoken
        accessibilityTraits = selected ? [.button, .selected] : [.button]
        isAccessibilityElement = true
        setNeedsLayout()
    }
}

final class ImportGridHeader: UICollectionReusableView {
    private let label = UILabel()
    private let button = UIButton(type: .system)
    private var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.systemBackground.withAlphaComponent(0.94)
        label.font = .preferredFont(forTextStyle: .subheadline).withBold()
        label.adjustsFontForContentSizeCategory = true
        // At large text the date shrinks a little before it is cut; it never runs past the edges.
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        button.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        addSubview(label)
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The button as wide as its title (at most a third of the row); the date gets the rest.
        let buttonWidth = min(max(60, button.intrinsicContentSize.width + 8), bounds.width / 3)
        label.frame = CGRect(x: 8, y: 0, width: max(0, bounds.width - buttonWidth - 16), height: bounds.height)
        button.frame = CGRect(x: bounds.width - buttonWidth - 8, y: 0, width: buttonWidth, height: bounds.height)
        button.contentHorizontalAlignment = .trailing
    }

    func configure(title: String, count: Int, allSelected: Bool, selecting: Bool, action: @escaping () -> Void) {
        label.text = "\(title) (\(count.formatted()))"
        self.action = action
        setAllSelected(allSelected)
        setSelecting(selecting)
    }

    /// A day's Select shows only while selecting: at rest the screen has one Select (in the toolbar).
    func setSelecting(_ selecting: Bool) {
        button.isHidden = !selecting
    }

    func setAllSelected(_ allSelected: Bool) {
        button.setTitle(allSelected ? "Deselect" : "Select", for: .normal)
    }

    @objc private func tapped() { action?() }
}

private extension UIFont {
    func withBold() -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}

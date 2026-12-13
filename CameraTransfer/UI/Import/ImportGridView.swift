import SwiftUI
import UIKit

/// The import grid: a UICollectionView (smooth with thousands of items), grouped by day / month /
/// year with section headers, pinch to change the thumbnail size, tap to select or open, drag across
/// cells to select a range while selecting.
struct ImportGridView: UIViewControllerRepresentable {
    let model: ImporterModel
    /// Called when an item is tapped outside selection mode.
    let onOpen: (String) -> Void

    func makeUIViewController(context: Context) -> ImportGridController {
        let controller = ImportGridController()
        controller.model = model
        controller.onOpen = onOpen
        return controller
    }

    func updateUIViewController(_ controller: ImportGridController, context: Context) {
        controller.onOpen = onOpen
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

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout(zoom: model?.zoomLevel ?? 1))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemBackground
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        view.addSubview(collectionView)

        let cellRegistration = UICollectionView.CellRegistration<ImportGridCell, String> { [weak self] cell, _, id in
            self?.configure(cell, id: id)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<ImportGridHeader>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, indexPath in
            guard let self, let model = self.model,
                  let sectionID = self.dataSource.sectionIdentifier(for: indexPath.section),
                  let section = model.sections.first(where: { $0.id == sectionID }) else { return }
            header.configure(title: ImportSections.title(for: section),
                             count: section.itemIDs.count,
                             allSelected: Set(section.itemIDs).isSubset(of: model.selection)) { [weak self] in
                MainActor.assumeIsolated {
                    self?.model?.selectSection(sectionID)
                }
            }
        }
        dataSource = UICollectionViewDiffableDataSource<String, String>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        collectionView.addGestureRecognizer(pinch)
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
        return UICollectionViewCompositionalLayout { _, environment in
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
        }
    }

    func sync(contentVersion: Int, selectionVersion: Int, zoom: Int, selecting: Bool, reasonsCount: Int, focused: String?) {
        guard isViewLoaded, let model else { return }
        if zoom != appliedZoom {
            appliedZoom = zoom
            collectionView.setCollectionViewLayout(makeLayout(zoom: zoom), animated: appliedContent >= 0)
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
        guard let anchor = dragAnchor, let model else { return }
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
        // Status on each thumbnail: checking, new (small dot), already in Photos, imported before.
        dim.isHidden = imported == nil && !(selecting && selected)
        newDot.isHidden = status != .new || fieldJPEG
        switch status {
        case .checking:
            importedMark.isHidden = false
            importedMark.image = UIImage(systemName: "ellipsis.circle.fill")
        case .inLibrary:
            importedMark.isHidden = false
            importedMark.image = UIImage(systemName: "photo.circle.fill")
        case .importedByApp:
            importedMark.isHidden = false
            importedMark.image = UIImage(systemName: "checkmark.circle.fill")
        case .new:
            importedMark.isHidden = !fieldJPEG
            importedMark.image = UIImage(systemName: "link.circle.fill")
        }
        check.isHidden = !selecting || compact && !selected
        check.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.tintColor = selected ? .tintColor : .white
        contentView.layer.borderWidth = focused ? 3 : 0
        contentView.layer.borderColor = UIColor.tintColor.cgColor
        var spoken = item.filename + ", " + (imported?.label ?? status.label)
        if fieldJPEG && imported == nil { spoken += ", its JPEG is already in Photos" }
        if selected { spoken += ", selected" }
        accessibilityLabel = spoken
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
        button.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        addSubview(label)
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let buttonWidth: CGFloat = 110
        label.frame = CGRect(x: 8, y: 0, width: bounds.width - buttonWidth - 16, height: bounds.height)
        button.frame = CGRect(x: bounds.width - buttonWidth - 8, y: 0, width: buttonWidth, height: bounds.height)
        button.contentHorizontalAlignment = .trailing
    }

    func configure(title: String, count: Int, allSelected: Bool, action: @escaping () -> Void) {
        label.text = "\(title)  (\(count))"
        self.action = action
        setAllSelected(allSelected)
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

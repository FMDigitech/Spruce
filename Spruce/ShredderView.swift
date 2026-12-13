import SwiftUI
import UniformTypeIdentifiers

struct ShredderView: View {
    @Environment(AppStore.self) private var store
    @State private var isChoosingFiles = false
    @State private var isDropTargeted = false
    @State private var isConfirmingShred = false

    private var totalSize: Int64 {
        store.shredItems.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    PageHeader(
                        title: "Overwrite and delete files",
                        subtitle: "Overwriting cannot guarantee physical erasure on SSDs or APFS. Use FileVault to protect stored data.",
                        systemImage: "flame.fill",
                        tint: Palette.amber
                    ) {
                        StatusLabel(title: "Permanent", systemImage: "exclamationmark.shield.fill", tint: Palette.amber)
                    }
                    .padding(.horizontal, -24)

                    stepHeader(
                        number: 1,
                        title: "Add files",
                        detail: "Choose the files you want to remove from this Mac permanently."
                    )
                    dropZone

                    stepHeader(
                        number: 2,
                        title: "Choose overwrite strength",
                        detail: "Extra passes are intended for magnetic storage and do not add a reliable guarantee on SSDs."
                    )
                    strengthOptions

                    stepHeader(
                        number: 3,
                        title: "Permanently shred",
                        detail: "Review the queue before starting. This action cannot be undone."
                    )
                    shredQueue
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }

            commitBar
                .frame(maxWidth: 820)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Palette.canvas)
                .overlay(alignment: .top) {
                    Divider().opacity(0.72)
                }
        }
        .fileImporter(isPresented: $isChoosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { store.addShredFiles(urls) }
        }
        .confirmationDialog(
            store.shredItems.count == 1 ? "Permanently shred 1 file?" : "Permanently shred \(store.shredItems.count) files?",
            isPresented: $isConfirmingShred,
            titleVisibility: .visible
        ) {
            Button("Shred Permanently", role: .destructive) { store.shredAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This overwrites and deletes regular files without following symbolic links. They will not go to Trash. SSD/APFS storage cannot guarantee physical erasure by overwriting.")
        }
    }

    private func stepHeader(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Palette.action, in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var dropZone: some View {
        Button { isChoosingFiles = true } label: {
            VStack(spacing: 16) {
                Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "doc.badge.plus")
                    .font(.system(size: 34, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isDropTargeted ? Palette.purple : Palette.secondary)

                VStack(spacing: 4) {
                    Text(isDropTargeted ? "Release to add files" : "Drop files here")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text("or choose files…")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Palette.purple)
                    Text("Deletion bypasses Trash and has no restore action.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.tertiary)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 154)
            .background(Palette.canvasRaised.opacity(isDropTargeted ? 0.86 : 0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Palette.purple : Palette.secondary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                    )
            )
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            store.addShredFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .accessibilityLabel("Drop files here or choose files")
    }

    private var strengthOptions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { strengthButtons }
            VStack(spacing: 8) { strengthButtons }
        }
    }

    @ViewBuilder
    private var strengthButtons: some View {
        strengthButton(
            passes: 1,
            title: "Fast",
            detail: "One overwrite pass"
        )
        strengthButton(
            passes: 3,
            title: "Balanced",
            detail: "Three overwrite passes"
        )
        strengthButton(
            passes: 7,
            title: "Maximum",
            detail: "For magnetic storage"
        )
    }

    private func strengthButton(passes: Int, title: String, detail: String) -> some View {
        let isSelected = store.shredPasses == passes

        return Button {
            store.shredPasses = passes
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.shield.fill" : "shield")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isSelected ? Palette.purple : Palette.tertiary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(title) · \(passes) \(passes == 1 ? "pass" : "passes")")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .background(
                isSelected ? Palette.purpleSoft.opacity(0.86) : Palette.canvasRaised.opacity(0.44),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Palette.purple.opacity(0.72) : Palette.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shredQueue: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Files to shred")
                    .font(.body.weight(.semibold))
                Spacer()
                Text(queueSummary)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.58)

            if store.shredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(Palette.tertiary)
                    Text("Add files to enable shredding")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.shredItems) { item in
                        ShredItemRow(item: item)
                        if item.id != store.shredItems.last?.id {
                            Divider().padding(.leading, 48).opacity(0.52)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .sprucedCard()
    }

    private var commitBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                commitWarning
                Spacer(minLength: 20)
                commitButton
            }

            VStack(alignment: .leading, spacing: 16) {
                commitWarning
                commitButton.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .background(Palette.canvasRaised.opacity(0.68), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Palette.amber.opacity(0.18), lineWidth: 1))
    }

    private var commitWarning: some View {
        Label(
            store.shredItems.isEmpty
                ? "Add files to enable permanent shredding."
                : "These files will be overwritten and permanently deleted.",
            systemImage: store.shredItems.isEmpty ? "shield" : "exclamationmark.triangle.fill"
        )
        .font(.callout.weight(.medium))
        .foregroundStyle(store.shredItems.isEmpty ? Palette.secondary : Palette.amber)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var commitButton: some View {
        Button(role: .destructive) {
            isConfirmingShred = true
        } label: {
            if store.isShredding {
                ProgressView().controlSize(.small).frame(minWidth: 150)
            } else {
                Label("Shred Permanently", systemImage: "trash.slash.fill")
                    .frame(minWidth: 150)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.red)
        .disabled(store.shredItems.isEmpty || store.isShredding)
    }

    private var queueSummary: String {
        guard !store.shredItems.isEmpty else { return "Empty" }
        let size = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
        return "\(store.shredItems.count) \(store.shredItems.count == 1 ? "item" : "items") · \(size)"
    }
}

private struct ShredItemRow: View {
    @Environment(AppStore.self) private var store
    let item: ShredItem

    var body: some View {
        HStack(spacing: 12) {
            IconChip(systemName: "doc.fill", tint: Palette.purple, size: 30, iconSize: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.url.lastPathComponent)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(item.url.deletingLastPathComponent().lastPathComponent)
                    .font(.subheadline)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(item.formattedSize)
                .font(.callout.monospacedDigit())
                .foregroundStyle(Palette.secondary)
            Button {
                store.removeShredItem(item)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Palette.tertiary)
            }
            .buttonStyle(.plain)
            .help("Remove from queue")
            .accessibilityLabel("Remove \(item.url.lastPathComponent) from queue")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
    }
}

#Preview {
    ShredderView()
        .environment(AppStore())
        .frame(width: 900, height: 700)
        .preferredColorScheme(.dark)
}

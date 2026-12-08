import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import VisionKit

struct LibraryView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \StudyDocument.createdAt, order: .reverse) private var documents: [StudyDocument]
    @Query(sort: \Subject.name) private var subjects: [Subject]
    @State private var processing = ProcessingService.shared

    @State private var showImporter = false
    @State private var showScanner = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var subjectFilter: UUID?
    @State private var search = ""
    @State private var renaming: StudyDocument?
    @State private var newName = ""
    @State private var foldering: StudyDocument?
    @State private var newFolder = ""
    @State private var creatingSubject = false
    @State private var newSubjectName = ""
    @State private var importError: String?

    private var filtered: [StudyDocument] {
        documents.filter { d in
            (subjectFilter == nil || d.subjectID == subjectFilter) &&
            (search.isEmpty || d.title.localizedCaseInsensitiveContains(search) || d.folder.localizedCaseInsensitiveContains(search))
        }
    }

    private var folders: [String] {
        Array(Set(filtered.map(\.folder))).sorted { a, b in a.isEmpty ? false : (b.isEmpty ? true : a < b) }
    }

    var body: some View {
        NavigationStack {
            List {
                subjectFilterSection
                if documents.isEmpty {
                    Section { uploadCard.listRowBackground(Color.clear) }
                }
                documentSections
                if !documents.isEmpty {
                    Section { uploadCard.listRowBackground(Color.clear) }
                }
            }
            .screenBackground()
            .navigationTitle("Bibliothek")
            .searchable(text: $search, prompt: "Dokumente suchen")
            .navigationDestination(for: StudyDocument.self) { DocumentDetailView(document: $0) }
            .navigationDestination(for: Topic.self) { TopicDetailView(topic: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { addMenu }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .image, .plainText, .text],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): urls.forEach { importFile($0) }
                case .failure(let e): importError = e.localizedDescription
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 20, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await importPhotos(items); photoItems = [] }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner { images in importScan(images) }.ignoresSafeArea()
            }
            .alert("Umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Speichern") { renaming?.title = newName; try? ctx.save(); renaming = nil }
                Button("Abbrechen", role: .cancel) { renaming = nil }
            }
            .alert("In Ordner verschieben", isPresented: Binding(get: { foldering != nil }, set: { if !$0 { foldering = nil } })) {
                TextField("Ordnername (leer = kein Ordner)", text: $newFolder)
                Button("Verschieben") { foldering?.folder = newFolder.trimmingCharacters(in: .whitespaces); try? ctx.save(); foldering = nil }
                Button("Abbrechen", role: .cancel) { foldering = nil }
            }
            .alert("Neues Fach", isPresented: $creatingSubject) {
                TextField("z. B. Biologie", text: $newSubjectName)
                Button("Anlegen") {
                    if !newSubjectName.trimmingCharacters(in: .whitespaces).isEmpty {
                        _ = SubjectCatalog.resolve(name: newSubjectName, emoji: nil, in: ctx)
                        try? ctx.save()
                    }
                    newSubjectName = ""
                }
                Button("Abbrechen", role: .cancel) { newSubjectName = "" }
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK") { importError = nil }
            } message: { Text(importError ?? "") }
        }
    }

    @ViewBuilder private var subjectFilterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { subjectFilter = nil } label: { Chip(text: "Alle", selected: subjectFilter == nil) }
                    ForEach(subjects) { s in
                        Button { subjectFilter = s.id } label: {
                            Chip(text: s.name, selected: subjectFilter == s.id, dot: subjectFilter == s.id ? nil : s.color)
                        }
                    }
                    Button { creatingSubject = true } label: { Chip(text: "Fach", systemImage: "plus") }
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
        }
    }

    @ViewBuilder private var documentSections: some View {
        ForEach(folders, id: \.self) { folder in
            Section {
                ForEach(filtered.filter { $0.folder == folder }) { doc in
                    documentRow(doc)
                }
            } header: {
                if folder.isEmpty {
                    Text("Meine Unterlagen")
                } else {
                    Label(folder, systemImage: "folder")
                }
            }
        }
    }

    private func documentRow(_ doc: StudyDocument) -> some View {
        NavigationLink(value: doc) {
            DocumentRow(document: doc, subject: subjects.first { $0.id == doc.subjectID })
        }
        .contextMenu { menu(for: doc) }
        .swipeActions {
            Button(role: .destructive) { processing.delete(doc, ctx: ctx) } label: { Label("Löschen", systemImage: "trash") }
            Button { newName = doc.title; renaming = doc } label: { Label("Umbenennen", systemImage: "pencil") }.tint(.gray)
        }
        .listRowBackground(Theme.surface)
    }

    private var addMenu: some View {
        Menu {
            Button { showImporter = true } label: { Label("Aus Dateien (PDF, Bild, Text)", systemImage: "folder") }
            Button { showPhotos = true } label: { Label("Aus Fotos", systemImage: "photo.on.rectangle") }
            if VNDocumentCameraViewController.isSupported {
                Button { showScanner = true } label: { Label("Arbeitsblatt scannen", systemImage: "doc.viewfinder") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.medium))
                .frame(width: 32, height: 32)
                .background(Theme.ink, in: Circle())
                .foregroundStyle(Theme.onInk)
        }
        .accessibilityLabel("Unterlagen hinzufügen")
    }

    private var uploadCard: some View {
        Menu {
            Button { showImporter = true } label: { Label("Aus Dateien", systemImage: "folder") }
            Button { showPhotos = true } label: { Label("Aus Fotos", systemImage: "photo.on.rectangle") }
            if VNDocumentCameraViewController.isSupported {
                Button { showScanner = true } label: { Label("Arbeitsblatt scannen", systemImage: "doc.viewfinder") }
            }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "doc.badge.plus").font(.system(size: 24)).foregroundStyle(.secondary)
                Text("PDF, Fotos oder Scans hinzufügen").font(.body.weight(.medium)).foregroundStyle(.primary)
                Text("Dateien, Kamera oder Fotomediathek, auch mehrere auf einmal").font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4])).foregroundStyle(Color.primary.opacity(0.18)))
        }
    }

    @ViewBuilder private func menu(for doc: StudyDocument) -> some View {
        Button { newName = doc.title; renaming = doc } label: { Label("Umbenennen", systemImage: "pencil") }
        Menu {
            Button("Kein Fach") { doc.subjectID = nil; try? ctx.save() }
            ForEach(subjects) { s in Button(s.name) { assign(doc, to: s) } }
        } label: { Label("Fach zuordnen", systemImage: "books.vertical") }
        Button { newFolder = doc.folder; foldering = doc } label: { Label("In Ordner verschieben", systemImage: "folder") }
        Button { processing.reanalyze(doc, ctx: ctx) } label: { Label("Neu analysieren", systemImage: "arrow.clockwise") }
        Button(role: .destructive) { processing.delete(doc, ctx: ctx) } label: { Label("Löschen", systemImage: "trash") }
    }

    private func assign(_ doc: StudyDocument, to subject: Subject) {
        doc.subjectID = subject.id
        let topics = (try? ctx.fetch(FetchDescriptor<Topic>())) ?? []
        for t in topics where t.belongs(to: doc.id) { t.subjectID = subject.id }
        try? ctx.save()
    }

    // MARK: Import

    private func importFile(_ url: URL) {
        do {
            let name = try FileStore.importFile(from: url)
            let ext = url.pathExtension.lowercased()
            let kind: DocumentKind = ext == "pdf" ? .pdf : (["txt", "md", "text", "csv", "rtf"].contains(ext) ? .text : .image)
            add(title: url.lastPathComponent, fileName: name, kind: kind)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        for (i, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let jpeg = image.jpegData(compressionQuality: 0.9),
                  let name = try? FileStore.save(data: jpeg, ext: "jpg") else { continue }
            add(title: "Foto \(Date.now.formatted(date: .abbreviated, time: .shortened))\(items.count > 1 ? " (\(i + 1))" : "")",
                fileName: name, kind: .image)
        }
    }

    private func importScan(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842) // A4 in Punkten
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            for img in images {
                ctx.beginPage()
                let scale = min(bounds.width / img.size.width, bounds.height / img.size.height)
                let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                img.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
        if let name = try? FileStore.save(data: data, ext: "pdf") {
            add(title: "Scan \(Date.now.formatted(date: .abbreviated, time: .shortened)).pdf", fileName: name, kind: .pdf)
        }
    }

    private func add(title: String, fileName: String, kind: DocumentKind) {
        let doc = StudyDocument(title: title, fileName: fileName, kind: kind, subjectID: subjectFilter)
        ctx.insert(doc)
        try? ctx.save()
        processing.enqueue(doc.id)
    }
}

// MARK: - Zeile

struct DocumentRow: View {
    let document: StudyDocument
    let subject: Subject?
    @State private var thumb: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            // Vorschau wie ein echtes Blatt Papier
            ZStack {
                Rectangle().fill(Color(hex: "#FBF8F1"))
                if let thumb {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Image(systemName: document.kind == .image ? "photo" : "doc.text").foregroundStyle(Color(hex: "#9A968C"))
                }
            }
            .frame(width: 40, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 2, y: 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(document.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                statusLine
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .task(id: document.fileName) {
            thumb = DocumentProcessor.thumbnail(for: document.fileURL, kind: document.kind)
        }
    }

    private var meta: String {
        var parts: [String] = []
        if document.pageCount > 0 { parts.append(document.kind == .image ? "Foto" : "\(document.pageCount) Seite\(document.pageCount == 1 ? "" : "n")") }
        if let subject { parts.append(subject.name) }
        if !document.folder.isEmpty { parts.append(document.folder) }
        return parts.isEmpty ? document.createdAt.formatted(date: .abbreviated, time: .omitted) : parts.joined(separator: " · ")
    }

    @ViewBuilder private var statusLine: some View {
        switch document.status {
        case .ready:
            HStack(spacing: 6) {
                Circle().fill(Theme.success).frame(width: 6, height: 6)
                Text("Analysiert · \(document.topicCount) Themen").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        case .failed:
            Label(document.errorMessage ?? "Fehler", systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(Theme.danger).lineLimit(2)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text("\(document.status.label) · \(Int(document.progress * 100)) %")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ProgressBar(value: document.progress, tint: Theme.accent)
            }
        }
    }
}

struct SmallDotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 6))
            configuration.title
        }
    }
}

// MARK: - Dokumentenscanner (VisionKit)

struct DocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onFinish(images)
            parent.dismiss()
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.dismiss() }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { parent.dismiss() }
    }
}

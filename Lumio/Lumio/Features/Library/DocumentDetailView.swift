import SwiftUI
import SwiftData
import PDFKit

struct DocumentDetailView: View {
    @Bindable var document: StudyDocument
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Topic.title) private var allTopics: [Topic]
    @Query private var subjects: [Subject]
    @State private var showViewer = false
    @State private var quizItem: IdentifiedConfig?
    @State private var confirmDelete = false

    private var topics: [Topic] { allTopics.filter { $0.belongs(to: document.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { showViewer = true } label: {
                    HStack(spacing: 14) {
                        DocumentRow(document: document, subject: subjects.first { $0.id == document.subjectID })
                        Image(systemName: "eye").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .card()

                if document.status.isWorking {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(document.status.label).font(.headline.weight(.medium))
                            Spacer()
                            Text("\(Int(document.progress * 100)) %").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ProgressBar(value: document.progress, tint: Theme.accent)
                        Text("Lumio liest das Dokument, erkennt Themen und erstellt Zusammenfassungen und Quizfragen. Du kannst die App währenddessen weiter benutzen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .card()
                }

                if let msg = document.errorMessage {
                    Label(msg, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary).card()
                }

                if !document.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Worum es geht").font(.headline.weight(.medium))
                        Text(document.summary).font(.subheadline)
                    }
                    .card()
                }

                if !topics.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Erkannte Themen").font(.headline.weight(.medium))
                            Text("\(topics.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ForEach(topics) { t in
                            NavigationLink(value: t) { TopicRow(topic: t) }.buttonStyle(.plain)
                            if t.id != topics.last?.id { Divider().overlay(Theme.hairline) }
                        }
                    }
                    .card()

                    Button {
                        quizItem = IdentifiedConfig(config: QuizConfig(mode: .document, topicID: nil, documentID: document.id,
                                                                       subjectID: document.subjectID, count: 12, title: document.title))
                    } label: { Text("Dokumentquiz starten") }
                    .buttonStyle(PrimaryButtonStyle())
                }

                HStack {
                    Button { ProcessingService.shared.reanalyze(document, ctx: ctx) } label: {
                        Label("Neu analysieren", systemImage: "arrow.clockwise")
                    }
                    .disabled(document.status.isWorking)
                    Spacer()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Löschen", systemImage: "trash") }
                }
                .font(.subheadline)
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .screenBackground()
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showViewer) {
            NavigationStack {
                DocumentViewer(document: document)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(document.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Fertig") { showViewer = false } }
            }
        }
        .fullScreenCover(item: $quizItem) { QuizSessionView(config: $0.config) }
        .confirmationDialog("Dokument löschen", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    ProcessingService.shared.delete(document, ctx: ctx)
                }
            }
        } message: { Text("Datei, Themen und Quizfragen dieses Dokuments werden entfernt.") }
    }
}

struct DocumentViewer: View {
    let document: StudyDocument
    var body: some View {
        switch document.kind {
        case .pdf:
            PDFKitView(url: document.fileURL)
        case .image:
            ScrollView([.horizontal, .vertical]) {
                if let img = UIImage(contentsOfFile: document.fileURL.path) {
                    Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: 900)
                }
            }
        case .text:
            ScrollView {
                Text((try? String(contentsOf: document.fileURL, encoding: .utf8)) ?? "")
                    .padding()
                    .textSelection(.enabled)
            }
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = PDFDocument(url: url)
        return v
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

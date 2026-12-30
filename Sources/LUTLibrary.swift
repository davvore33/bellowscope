import Foundation

/// Un 3D LUT in formato ".cube" (lo standard Adobe/Resolve: lo stesso che importa/esporta
/// DaVinci Resolve). Supporta solo LUT 3D (LUT_3D_SIZE), non 1D: è il caso comune per i look
/// di color grading.
struct LUT3D {
    let title: String
    let size: Int
    /// RGBA float (0...1), ordinata rosso-più-veloce come da spec .cube — lo stesso ordine
    /// richiesto dal filtro Core Image CIColorCube.
    let rgbaData: [Float]
}

enum LUTParseError: Error, LocalizedError, Equatable {
    case unsupported1D
    case malformed

    var errorDescription: String? {
        switch self {
        case .unsupported1D: return String(localized: "LUT 1D non supportata (serve un 3D LUT .cube).")
        case .malformed: return String(localized: "File .cube non valido o incompleto.")
        }
    }
}

/// Il file `.cube` arriva da fuori: dimensioni e valori si controllano prima di usarli.
enum LUTParser {
    /// Un cubo da 128 occupa circa 60 MB di testo.
    static let maxFileBytes = 100 * 1024 * 1024
    static let sizes = 2...128

    static func parse(contentsOf url: URL, title: String) throws -> LUT3D {
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes <= maxFileBytes else { throw LUTParseError.malformed }
        let text = try String(contentsOf: url, encoding: .utf8)
        var size = 0
        var triples: [(Float, Float, Float)] = []
        triples.reserveCapacity(4096)

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            if line.hasPrefix("LUT_1D_SIZE") {
                throw LUTParseError.unsupported1D
            }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(separator: " ")
                size = Int(parts.last ?? "") ?? 0
                // Subito: più avanti si calcola il cubo, che con un numero enorme va in overflow.
                guard sizes.contains(size) else { throw LUTParseError.malformed }
                continue
            }
            // TITLE, DOMAIN_MIN, DOMAIN_MAX: ignorati, assumiamo il dominio comune 0...1.
            guard let first = line.first, first.isNumber || first == "-" || first == "." else { continue }

            let comps = line.split(separator: " ").compactMap { Float($0) }
            if comps.count >= 3 {
                guard comps[0].isFinite, comps[1].isFinite, comps[2].isFinite else { throw LUTParseError.malformed }
                triples.append((comps[0], comps[1], comps[2]))
            }
        }

        guard size > 0, triples.count == size * size * size else {
            throw LUTParseError.malformed
        }

        var rgba = [Float](repeating: 0, count: triples.count * 4)
        for (i, t) in triples.enumerated() {
            rgba[i * 4] = t.0
            rgba[i * 4 + 1] = t.1
            rgba[i * 4 + 2] = t.2
            rgba[i * 4 + 3] = 1.0
        }
        return LUT3D(title: title, size: size, rgbaData: rgba)
    }
}

/// Una cartella nell'albero delle LUT (Documents/LUTs e sottocartelle), per la navigazione a
/// sottocartelle vere nel selettore: ogni livello annidato nel filesystem resta visibile come
/// proprio livello nella UI, invece di essere appiattito.
final class LUTFolderNode: Identifiable {
    let id = UUID()
    let name: String
    let subfolders: [LUTFolderNode]
    let luts: [URL]

    init(name: String, subfolders: [LUTFolderNode], luts: [URL]) {
        self.name = name
        self.subfolders = subfolders
        self.luts = luts
    }

    var isEmpty: Bool { subfolders.isEmpty && luts.isEmpty }
}

/// Gestisce la cartella locale delle LUT importate (Documents/LUTs), cosi' restano disponibili
/// tra un lancio e l'altro dell'app senza dover tenere l'URL (security-scoped e temporaneo)
/// restituito dal document picker.
enum LUTLibrary {
    private static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Ricostruisce l'albero delle cartelle così come sta su disco: ogni sottocartella diventa
    /// un nodo proprio, a qualunque profondità, invece di appiattire tutto a un solo livello.
    static func buildTree() -> LUTFolderNode {
        scan(directory, name: "LUT")
    }

    private static func scan(_ dir: URL, name: String) -> LUTFolderNode {
        let contents = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var subfolders: [LUTFolderNode] = []
        var luts: [URL] = []
        for item in contents {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let child = scan(item, name: item.lastPathComponent)
                if !child.isEmpty { subfolders.append(child) }
            } else if item.pathExtension.lowercased() == "cube" {
                luts.append(item)
            }
        }
        subfolders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        luts.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return LUTFolderNode(name: name, subfolders: subfolders, luts: luts)
    }

    /// Copia il file scelto dal document picker in una sottocartella dedicata ("Importate"),
    /// cosi' resta leggibile anche dopo che l'URL security-scoped originale scade, e compare
    /// come propria categoria nel selettore invece di finire sparsa nella radice.
    @discardableResult
    static func importLUT(from sourceURL: URL) throws -> URL {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        // Valida il contenuto prima di copiarlo: un file non valido non entra nella libreria.
        _ = try LUTParser.parse(contentsOf: sourceURL, title: sourceURL.deletingPathExtension().lastPathComponent)

        let importedDir = directory.appendingPathComponent("Importate", isDirectory: true)
        try? FileManager.default.createDirectory(at: importedDir, withIntermediateDirectories: true)
        let destination = importedDir.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        return destination
    }

    static func relativePath(of url: URL) -> String? {
        let parts = url.pathComponents
        guard let index = parts.lastIndex(of: directory.lastPathComponent), index + 1 < parts.count else { return nil }
        return parts[(index + 1)...].joined(separator: "/")
    }

    /// `nil` se nel frattempo il file è stato cancellato.
    static func url(forRelativePath path: String) -> URL? {
        let url = directory.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func title(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}

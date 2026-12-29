import AVFoundation
import CoreLocation
import ImageIO

/// Posizione da scrivere in foto e video. Spento di default; il permesso si chiede solo quando
/// l'utente lo accende, e la posizione si aggiorna solo con l'app in primo piano.
final class LocationTagger: NSObject, ObservableObject, CLLocationManagerDelegate {
    private static let enabledKey = "geotagEnabled"

    /// Solo main thread.
    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
    @Published private(set) var hasFix = false
    @Published var isDenied = false

    private let manager = CLLocationManager()
    private let lock = NSLock()
    private var last: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            start()
        } else {
            manager.stopUpdatingLocation()
            store(nil)
            hasFix = false
        }
    }

    /// All'avvio e quando il permesso cambia.
    func start() {
        guard isEnabled else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        default:
            setEnabled(false)
            isDenied = true
        }
    }

    /// Ultima posizione, se abbastanza recente. Chiamabile da qualsiasi thread.
    var current: CLLocation? {
        lock.lock()
        defer { lock.unlock() }
        guard let last, Geotag.isUsable(last) else { return nil }
        return last
    }

    private func store(_ location: CLLocation?) {
        lock.lock()
        last = location
        lock.unlock()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        start()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isEnabled, let location = locations.last else { return }
        store(location)
        hasFix = true
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in EventLog.shared.add("GPS", "errore: \(message)") }
    }
}

enum Geotag {
    /// Una posizione vecchia di minuti metterebbe la foto nel posto sbagliato. Fermi, gli
    /// aggiornamenti si diradano: cinque minuti di margine.
    static func isUsable(_ location: CLLocation, now: Date = Date()) -> Bool {
        location.horizontalAccuracy >= 0 && now.timeIntervalSince(location.timestamp) < 300
    }

    /// Dizionario EXIF GPS: valori assoluti più riferimento N/S, E/O.
    static func exif(for location: CLLocation) -> [String: Any] {
        let coordinate = location.coordinate
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        var result: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(coordinate.latitude),
            kCGImagePropertyGPSLatitudeRef as String: coordinate.latitude >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude as String: abs(coordinate.longitude),
            kCGImagePropertyGPSLongitudeRef as String: coordinate.longitude >= 0 ? "E" : "W",
            kCGImagePropertyGPSHPositioningError as String: location.horizontalAccuracy,
        ]
        formatter.dateFormat = "yyyy:MM:dd"
        result[kCGImagePropertyGPSDateStamp as String] = formatter.string(from: location.timestamp)
        formatter.dateFormat = "HH:mm:ss"
        result[kCGImagePropertyGPSTimeStamp as String] = formatter.string(from: location.timestamp)
        if location.verticalAccuracy >= 0 {
            result[kCGImagePropertyGPSAltitude as String] = abs(location.altitude)
            result[kCGImagePropertyGPSAltitudeRef as String] = location.altitude >= 0 ? 0 : 1
        }
        return result
    }

    /// Formato ISO 6709 usato dai filmati QuickTime, es. `+45.4642+009.1900+120.000/`.
    static func iso6709(for location: CLLocation) -> String {
        let coordinate = location.coordinate
        let altitude = location.verticalAccuracy >= 0 ? String(format: "%+.3f", location.altitude) : ""
        return String(format: "%+08.4f%+09.4f", coordinate.latitude, coordinate.longitude) + altitude + "/"
    }

    static func movieMetadata(for location: CLLocation) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataLocationISO6709
        item.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        item.value = iso6709(for: location) as NSString
        return item
    }
}

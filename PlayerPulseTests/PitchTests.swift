import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.12 (E37): Spielfeld = Rechteck aus Mittelpunkt, Länge, Breite und Ausrichtung (Kurs Tor A → Tor B, Grad im
// Uhrzeigersinn ab Nord). Die Platzkoordinaten werden gegen eine unabhängige Kugelrechnung geprüft (Zielpunkt aus Entfernung
// und Kurs, Haversine) – nicht nur gegen die eigene Umkehrfunktion.

/// Unabhängige Großkreis-Rechnung für die Tests – bewusst nicht die ebene Näherung aus `PitchGeometry`.
enum Sphere {
    static let radius = PitchGeometry.earthRadius

    /// Zielpunkt `distance` m vom Start in Richtung `bearing` (Grad ab Nord im Uhrzeigersinn).
    static func destination(_ start: GeoPoint, distance: Double, bearing: Double) -> GeoPoint {
        let delta = distance / radius, theta = bearing * .pi / 180
        let phi1 = start.latitude * .pi / 180, lambda1 = start.longitude * .pi / 180
        let phi2 = asin(sin(phi1) * cos(delta) + cos(phi1) * sin(delta) * cos(theta))
        let lambda2 = lambda1 + atan2(sin(theta) * sin(delta) * cos(phi1), cos(delta) - sin(phi1) * sin(phi2))
        return GeoPoint(latitude: phi2 * 180 / .pi, longitude: lambda2 * 180 / .pi)
    }

    /// Haversine, m.
    static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let dPhi = (b.latitude - a.latitude) * .pi / 180, dLambda = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dPhi / 2) * sin(dPhi / 2)
            + cos(a.latitude * .pi / 180) * cos(b.latitude * .pi / 180) * sin(dLambda / 2) * sin(dLambda / 2)
        return 2 * radius * asin(min(1, h.squareRoot()))
    }

    /// Punkt in Platzachsen (`along` Richtung Tor B, `across` nach rechts mit Blick auf Tor B) über Entfernung und Kurs.
    static func point(along: Double, across: Double, on pitch: Pitch) -> GeoPoint {
        let distance = (along * along + across * across).squareRoot()
        guard distance > 0 else { return pitch.center }
        return destination(pitch.center, distance: distance, bearing: pitch.bearing + atan2(across, along) * 180 / .pi)
    }
}

/// Äquator, München (48° N), Oulu (65° N), Sydney und Ushuaia (Südhalbkugel).
let pitchTestPlaces = [GeoPoint(latitude: 0, longitude: 9.5), GeoPoint(latitude: 48.137, longitude: 11.575),
                       GeoPoint(latitude: 65.012, longitude: 25.465), GeoPoint(latitude: -33.869, longitude: 151.209),
                       GeoPoint(latitude: -54.807, longitude: -68.304)]
let pitchTestBearings: [Double] = [0, 37, 90, 180, 270, 359.9]
private let sizes: [(length: Double, width: Double)] = [(105, 68), (50, 30), (20, 10)]
private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)

/// Jede Kombination aus Ort, Ausrichtung und Größe.
private var allPitches: [Pitch] {
    pitchTestPlaces.flatMap { center in
        pitchTestBearings.flatMap { bearing in
            sizes.map { Pitch(name: "Test", center: center, length: $0.length, width: $0.width, bearing: bearing) }
        }
    }
}

private func label(_ pitch: Pitch) -> String {
    "\(pitch.center.latitude)° \(pitch.bearing)° \(pitch.length)×\(pitch.width)"
}

private func isNear(_ position: PitchPosition, _ x: Double, _ y: Double, _ tolerance: Double = 1e-9) -> Bool {
    abs(position.x - x) <= tolerance && abs(position.y - y) <= tolerance
}

// MARK: - Achsen und Ausrichtung

struct PitchAxesTests {
    /// Kompass: Tor B liegt in Richtung `bearing`, „rechts“ (Blick auf Tor B) 90° weiter im Uhrzeigersinn.
    @Test func compassDirections() {
        func pitch(_ bearing: Double) -> Pitch { Pitch(name: "", center: munich, length: 100, width: 60, bearing: bearing) }
        func goalB(_ bearing: Double) -> GeoPoint { PitchGeometry.geo(along: 50, across: 0, pitch: pitch(bearing)) }
        func right(_ bearing: Double) -> GeoPoint { PitchGeometry.geo(along: 0, across: 30, pitch: pitch(bearing)) }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

        // 0°: Tor B im Norden, rechts = Osten.
        #expect(goalB(0).latitude > munich.latitude && same(goalB(0).longitude, munich.longitude))
        #expect(right(0).longitude > munich.longitude && same(right(0).latitude, munich.latitude))
        // 90°: Tor B im Osten, rechts = Süden.
        #expect(goalB(90).longitude > munich.longitude && same(goalB(90).latitude, munich.latitude))
        #expect(right(90).latitude < munich.latitude && same(right(90).longitude, munich.longitude))
        // 180°: Tor B im Süden, rechts = Westen.
        #expect(goalB(180).latitude < munich.latitude && same(goalB(180).longitude, munich.longitude))
        #expect(right(180).longitude < munich.longitude && same(right(180).latitude, munich.latitude))
        // 270°: Tor B im Westen, rechts = Norden.
        #expect(goalB(270).longitude < munich.longitude && same(goalB(270).latitude, munich.latitude))
        #expect(right(270).latitude > munich.latitude && same(right(270).longitude, munich.longitude))
        // 359,9°: fast Norden, minimal nach Westen.
        #expect(goalB(359.9).latitude > munich.latitude && goalB(359.9).longitude < munich.longitude)
    }

    /// Unabhängig nachgerechnet (Großkreis): Punkte in Platzachsen landen auf < 1 cm dort, wo sie hingehören – für jede
    /// Ausrichtung (0°, 37°, 90°, 180°, 270°, 359,9°), Größe (105×68, 50×30, 20×10) und Breite (0°, 48°, 65°, Süden).
    @Test func localMatchesSphericalDistanceAndBearing() {
        for pitch in allPitches {
            let l = pitch.length / 2, w = pitch.width / 2
            let offsets: [(Double, Double)] = [(l, 0), (0, w), (-l, -w), (l, w), (l + 7, -w - 3), (-13.3, 21.7)]
            for (along, across) in offsets {
                let local = PitchGeometry.local(Sphere.point(along: along, across: across, on: pitch), pitch: pitch)
                #expect(abs(local.along - along) < 0.01 && abs(local.across - across) < 0.01,
                        "\(label(pitch)) (\(along), \(across)) → \(local.along), \(local.across)")
            }
        }
    }

    /// Breitengrade: 50 m nach Osten sind überall 50 m quer (Faktor cos φ) – am Äquator, bei 48° und 65° N und im Süden.
    @Test(arguments: pitchTestPlaces) func metersAtAnyLatitude(center: GeoPoint) {
        let pitch = Pitch(name: "", center: center, length: 105, width: 68, bearing: 0)
        let east = PitchGeometry.local(Sphere.destination(center, distance: 50, bearing: 90), pitch: pitch)
        #expect(abs(east.across - 50) < 0.01 && abs(east.along) < 0.01)
        let north = PitchGeometry.local(Sphere.destination(center, distance: 50, bearing: 0), pitch: pitch)
        #expect(abs(north.along - 50) < 0.01 && abs(north.across) < 0.01)
        let southWest = PitchGeometry.local(Sphere.destination(center, distance: 40, bearing: 225), pitch: pitch)
        #expect(abs(southWest.along + 40 / 2.0.squareRoot()) < 0.01 && abs(southWest.across + 40 / 2.0.squareRoot()) < 0.01)
    }

    /// Rundreise local → geo → local und geo → local → geo: jeweils < 1 cm (tatsächlich exakt bis auf Rundung).
    @Test func roundTripBelowOneCentimeter() {
        for pitch in allPitches {
            let l = pitch.length / 2, w = pitch.width / 2
            let offsets: [(Double, Double)] = [(0, 0), (l, w), (-l, w), (l + 7, -w - 3), (-2 * l, 2 * w), (-13.3, 21.7)]
            for (along, across) in offsets {
                let back = PitchGeometry.local(PitchGeometry.geo(along: along, across: across, pitch: pitch), pitch: pitch)
                #expect(abs(back.along - along) < 0.01 && abs(back.across - across) < 0.01, "\(label(pitch))")
                let original = Sphere.point(along: along, across: across, on: pitch)
                let local = PitchGeometry.local(original, pitch: pitch)
                let again = PitchGeometry.geo(along: local.along, across: local.across, pitch: pitch)
                #expect(Sphere.distance(original, again) < 0.01, "\(label(pitch))")
            }
        }
    }

    /// Position 0…1: x über die Breite (0 = links mit Blick auf Tor B), y über die Länge (0 = Tor A); außerhalb unbegrenzt.
    @Test func normalizedPosition() {
        let pitch = Pitch(name: "", center: munich, length: 100, width: 60, bearing: 37)
        func position(_ along: Double, _ across: Double) -> PitchPosition {
            PitchGeometry.position(PitchGeometry.geo(along: along, across: across, pitch: pitch), pitch: pitch)
        }
        #expect(isNear(position(0, 0), 0.5, 0.5))
        #expect(isNear(position(-50, 0), 0.5, 0))   // Tor A
        #expect(isNear(position(50, 0), 0.5, 1))    // Tor B
        #expect(isNear(position(0, -30), 0, 0.5))   // linke Seitenlinie
        #expect(isNear(position(0, 30), 1, 0.5))    // rechte Seitenlinie
        #expect(isNear(position(60, -36), -0.1, 1.1)) // nicht begrenzt
    }
}

// MARK: - Ecken

struct PitchCornerTests {
    /// Reihenfolge Tor A links, Tor A rechts, Tor B rechts, Tor B links; Seiten und Diagonale in echten Metern (Haversine).
    @Test func cornersOrderAndSize() {
        for pitch in allPitches {
            let corners = PitchGeometry.corners(pitch)
            #expect(corners.count == 4)
            let positions = corners.map { PitchGeometry.position($0, pitch: pitch) }
            let expected: [(Double, Double)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
            for (position, (x, y)) in zip(positions, expected) {
                #expect(isNear(position, x, y), "\(label(pitch))")
            }
            #expect(abs(Sphere.distance(corners[0], corners[1]) - pitch.width) < 0.01, "\(label(pitch))")
            #expect(abs(Sphere.distance(corners[1], corners[2]) - pitch.length) < 0.01, "\(label(pitch))")
            #expect(abs(Sphere.distance(corners[0], corners[2]) - (pitch.length * pitch.length + pitch.width * pitch.width).squareRoot()) < 0.01)
            let bRight = Sphere.point(along: pitch.length / 2, across: pitch.width / 2, on: pitch)
            #expect(Sphere.distance(corners[2], bRight) < 0.01, "\(label(pitch))")
        }
    }

    /// 0° (Tor B im Norden): Südwest, Südost, Nordost, Nordwest. 90° (Tor B im Osten): Nordwest, Südwest, Südost, Nordost.
    @Test func cornersOnTheCompass() {
        let north = PitchGeometry.corners(Pitch(name: "", center: munich, length: 105, width: 68, bearing: 0))
        #expect(north[0].latitude < munich.latitude && north[0].longitude < munich.longitude)
        #expect(north[1].latitude < munich.latitude && north[1].longitude > munich.longitude)
        #expect(north[2].latitude > munich.latitude && north[2].longitude > munich.longitude)
        #expect(north[3].latitude > munich.latitude && north[3].longitude < munich.longitude)
        let east = PitchGeometry.corners(Pitch(name: "", center: munich, length: 105, width: 68, bearing: 90))
        #expect(east[0].latitude > munich.latitude && east[0].longitude < munich.longitude)
        #expect(east[1].latitude < munich.latitude && east[1].longitude < munich.longitude)
        #expect(east[2].latitude < munich.latitude && east[2].longitude > munich.longitude)
        #expect(east[3].latitude > munich.latitude && east[3].longitude > munich.longitude)
    }
}

// MARK: - Innerhalb / knapp außerhalb / außerhalb

struct PitchPlacementTests {
    /// Echte Geo-Punkte (Kugelrechnung) für jede Ausrichtung, Größe und Breite: innen, ≤ 5 m draußen (auch diagonal an der
    /// Ecke) = nearby, weiter = outside – die Ecke zählt diagonal, nicht je Achse.
    @Test func insideNearbyOutside() {
        for pitch in allPitches {
            let l = pitch.length / 2, w = pitch.width / 2
            func placed(_ along: Double, _ across: Double) -> PitchGeometry.Placement {
                let position = PitchGeometry.position(Sphere.point(along: along, across: across, on: pitch), pitch: pitch)
                return PitchGeometry.placement(position, pitch: pitch)
            }
            let name = label(pitch)
            #expect(placed(0, 0) == .inside, "\(name)")
            #expect(placed(l - 0.5, w - 0.5) == .inside, "\(name)")
            #expect(placed(-l + 0.5, -w + 0.5) == .inside, "\(name)")
            // Knapp außerhalb (GPS-Fehler, Einwurf, Ecke).
            #expect(placed(l + 4.9, 0) == .nearby, "\(name)")     // hinter Tor B
            #expect(placed(-l - 4.9, 0) == .nearby, "\(name)")    // hinter Tor A
            #expect(placed(0, w + 4.9) == .nearby, "\(name)")     // rechts
            #expect(placed(0, -w - 4.9) == .nearby, "\(name)")    // links
            #expect(placed(l + 3.5, w + 3.5) == .nearby, "\(name)") // Ecke diagonal 4,95 m
            // Außerhalb.
            #expect(placed(l + 5.1, 0) == .outside, "\(name)")
            #expect(placed(0, -w - 5.1) == .outside, "\(name)")
            #expect(placed(-l - 3.6, -w - 3.6) == .outside, "\(name)") // je Achse 3,6 m, diagonal 5,09 m
            #expect(placed(l + 4, -w - 4) == .outside, "\(name)")      // diagonal 5,66 m
            #expect(placed(3 * l, 0) == .outside, "\(name)")
        }
    }

    /// Exakte Grenzen (128 × 64 m, alle Werte binär exakt): Linie = innen, genau 5 m = nearby, darüber outside;
    /// Ecke (3, 4) m = 5 m diagonal → nearby, (4, 4) m = 5,66 m → outside.
    @Test func exactBoundaries() {
        let pitch = Pitch(name: "", center: munich, length: 128, width: 64, bearing: 0)
        func placement(_ x: Double, _ y: Double) -> PitchGeometry.Placement {
            PitchGeometry.placement(PitchPosition(x: x, y: y), pitch: pitch)
        }
        func outside(_ x: Double, _ y: Double) -> Double { PitchGeometry.distanceOutside(PitchPosition(x: x, y: y), pitch: pitch) }
        #expect(placement(0, 0) == .inside && placement(1, 1) == .inside && placement(0.5, 1) == .inside)
        #expect(outside(0.3, 0.7) == 0)
        #expect(outside(1 + 5.0 / 64, 0.5) == 5 && placement(1 + 5.0 / 64, 0.5) == .nearby)
        #expect(outside(0.5, -5.0 / 128) == 5 && placement(0.5, -5.0 / 128) == .nearby)
        #expect(placement(1 + 5.25 / 64, 0.5) == .outside)
        #expect(placement(0.5, 1 + 5.25 / 128) == .outside)
        #expect(outside(1 + 3.0 / 64, 1 + 4.0 / 128) == 5 && placement(1 + 3.0 / 64, 1 + 4.0 / 128) == .nearby)
        #expect(placement(-4.0 / 64, -4.0 / 128) == .outside)
        #expect(abs(outside(-4.0 / 64, -4.0 / 128) - 32.0.squareRoot()) < 1e-12)
        #expect(PitchGeometry.tolerance == 5)
    }
}

// MARK: - Position drehen / begrenzen

struct PitchPositionTests {
    /// Seitenwechsel = 180° (rechter Flügel bleibt rechts, bezogen auf die Angriffsrichtung); zweimal = unverändert.
    @Test func rotatedAndClamped() {
        let position = PitchPosition(x: 0.2, y: 0.9)
        #expect(isNear(position.rotated, 0.8, 0.1))
        #expect(isNear(position.rotated.rotated, 0.2, 0.9))
        #expect(PitchPosition(x: 0.5, y: 0.5).rotated == PitchPosition(x: 0.5, y: 0.5))
        #expect(PitchPosition(x: -0.3, y: 1.4).clamped == PitchPosition(x: 0, y: 1))
        #expect(PitchPosition(x: 1.2, y: -0.1).clamped == PitchPosition(x: 1, y: 0))
        #expect(position.clamped == position)
    }
}

// MARK: - Bereinigen

struct PitchSanitizeTests {
    private func pitch(length: Double = 105, width: Double = 68, bearing: Double = 0, name: String = "Platz",
                       place: String? = nil, center: GeoPoint = munich) -> Pitch {
        Pitch(name: name, place: place, center: center, length: length, width: width, bearing: bearing)
    }

    /// Maße in die Grenzen 20…130 m (Länge) und 10…100 m (Breite).
    @Test func dimensionsAreClamped() {
        #expect(Pitch.lengthRange == 20...130 && Pitch.widthRange == 10...100)
        #expect(pitch(length: 0).sanitized()?.length == 20)
        #expect(pitch(length: -50).sanitized()?.length == 20)
        #expect(pitch(length: 19.99).sanitized()?.length == 20)
        #expect(pitch(length: 20).sanitized()?.length == 20)
        #expect(pitch(length: 130).sanitized()?.length == 130)
        #expect(pitch(length: 500).sanitized()?.length == 130)
        #expect(pitch(width: 0).sanitized()?.width == 10)
        #expect(pitch(width: 9.5).sanitized()?.width == 10)
        #expect(pitch(width: 100).sanitized()?.width == 100)
        #expect(pitch(width: 101).sanitized()?.width == 100)
    }

    /// Ausrichtung immer 0…<360°: 360 → 0, negativ von 360 abwärts, große Werte modulo 360.
    @Test func bearingIsNormalized() {
        let cases: [(Double, Double)] = [(0, 0), (37, 37), (359.9, 359.9), (360, 0), (360.5, 0.5), (720, 0), (-90, 270),
                                         (-360, 0), (-370, 350), (-0.5, 359.5), (1_000_000, 280), (-0.0, 0)]
        for (input, expected) in cases {
            let bearing = pitch(bearing: input).sanitized()?.bearing
            #expect(bearing.map { abs($0 - expected) < 1e-9 && $0 >= 0 && $0 < 360 } == true, "\(input) → \(String(describing: bearing))")
        }
        // Winzig negativ: 360 − ε rundet auf 360 – muss trotzdem im Bereich landen.
        for input in [-1e-14, -1e-12, -Double.ulpOfOne, -Double.leastNonzeroMagnitude] {
            let bearing = pitch(bearing: input).sanitized()?.bearing
            #expect(bearing.map { $0 >= 0 && $0 < 360 } == true, "\(input) → \(String(describing: bearing))")
        }
    }

    /// Unbrauchbare Geometrie (nicht endlich, Mittelpunkt ungültig) → nil, wird nie gespeichert.
    @Test func invalidGeometryIsRejected() {
        #expect(pitch(length: .nan).sanitized() == nil)
        #expect(pitch(length: .infinity).sanitized() == nil)
        #expect(pitch(width: .nan).sanitized() == nil)
        #expect(pitch(width: -.infinity).sanitized() == nil)
        #expect(pitch(bearing: .nan).sanitized() == nil)
        #expect(pitch(bearing: .infinity).sanitized() == nil)
        let invalid = [GeoPoint(latitude: 90.001, longitude: 0), GeoPoint(latitude: -91, longitude: 0),
                       GeoPoint(latitude: 0, longitude: 180.5), GeoPoint(latitude: 0, longitude: -181),
                       GeoPoint(latitude: .nan, longitude: 0), GeoPoint(latitude: 0, longitude: .infinity),
                       GeoPoint(latitude: -180, longitude: -180)] // kCLLocationCoordinate2DInvalid
        for center in invalid {
            #expect(!center.isValid, "\(center)")
            #expect(pitch(center: center).sanitized() == nil, "\(center)")
        }
        for center in [GeoPoint(latitude: 90, longitude: 180), GeoPoint(latitude: -90, longitude: -180), GeoPoint(latitude: 0, longitude: 0)] {
            #expect(center.isValid, "\(center)")
        }
    }

    /// Name nie leer („Spielfeld“), Ort leer → nil; beides getrimmt.
    @Test func namesAreTrimmed() {
        #expect(pitch(name: "  Sportpark Nord \n").sanitized()?.name == "Sportpark Nord")
        #expect(pitch(name: "").sanitized()?.name == "Spielfeld")
        #expect(pitch(name: " \n\t").sanitized()?.name == "Spielfeld")
        #expect(pitch(place: "  SV Test ").sanitized()?.place == "SV Test")
        #expect(pitch(place: "   ").sanitized()?.place == nil)
        #expect(pitch(place: nil).sanitized()?.place == nil)
    }

    /// Sonst bleibt alles (ID, Mittelpunkt, Angriff, Zeitstempel); zweimal bereinigen = einmal.
    @Test func sanitizeKeepsTheRestAndIsIdempotent() throws {
        let input = Pitch(id: UUID(), name: " A ", place: "B", center: munich, length: 140, width: 5, bearing: -45, attack: .towardA,
                          updatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000))
        let once = try #require(input.sanitized())
        #expect(once.id == input.id && once.center == input.center && once.attack == .towardA && once.updatedAt == input.updatedAt)
        #expect(once.length == 130 && once.width == 10 && once.bearing == 315 && once.name == "A")
        #expect(once.sanitized() == once)
    }
}

// MARK: - Gespeichertes Format (tolerant)

struct PitchCodingTests {
    private let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    private func decode(_ json: String) throws -> Pitch {
        try JSONDecoder().decode(Pitch.self, from: Data(json.utf8))
    }

    private func geometry(_ extra: String = "") -> String {
        #"{"id":"\#(id.uuidString)","center":{"latitude":48.1,"longitude":11.5},"length":100,"width":64,"bearing":37.5\#(extra)}"#
    }

    /// Schlüssel sind gespeichertes Format (nie umbenennen): Handgeschriebenes JSON liest sich, Kodieren ist verlustfrei.
    @Test func storedKeysAndRoundTrip() throws {
        let json = geometry(#","name":"Sportpark","place":"SV Test","attack":"towardA","updatedAt":800000000"#)
        let pitch = try decode(json)
        #expect(pitch == Pitch(id: id, name: "Sportpark", place: "SV Test", center: GeoPoint(latitude: 48.1, longitude: 11.5),
                               length: 100, width: 64, bearing: 37.5, attack: .towardA,
                               updatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        let encoded = try JSONEncoder().encode(pitch)
        #expect(try JSONDecoder().decode(Pitch.self, from: encoded) == pitch)
        let keys = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        #expect(Set(keys) == ["id", "name", "place", "center", "length", "width", "bearing", "attack", "updatedAt"])
        #expect(AttackDirection.towardB.rawValue == "towardB" && AttackDirection.towardA.rawValue == "towardA")
    }

    /// Nur die Geometrie ist Pflicht; Name, Ort, Angriff, Zeitstempel werden bei Fehlern leer (unbekannte Schlüssel egal).
    @Test func toleratesMissingOrBrokenOptionalFields() throws {
        let minimal = try decode(geometry())
        #expect(minimal.name == "" && minimal.place == nil && minimal.attack == nil && minimal.updatedAt == .distantPast)
        #expect(minimal.sanitized()?.name == "Spielfeld")
        let broken = try decode(geometry(#","name":5,"place":["x"],"attack":"towardC","updatedAt":"gestern","future":true"#))
        #expect(broken.name == "" && broken.place == nil && broken.attack == nil && broken.updatedAt == .distantPast)
        #expect(broken.center == GeoPoint(latitude: 48.1, longitude: 11.5) && broken.length == 100 && broken.width == 64)
        let nullAttack = try decode(geometry(#","attack":null"#))
        #expect(nullAttack.attack == nil)
    }

    /// Fehlt Geometrie oder ID (oder ist sie falsch getippt), fällt der Platz weg – nie ein Platz mit erfundenen Werten.
    @Test func geometryIsRequired() {
        let variants = [
            #"{"center":{"latitude":48.1,"longitude":11.5},"length":100,"width":64,"bearing":37.5}"#,
            #"{"id":"\#(id.uuidString)","length":100,"width":64,"bearing":37.5}"#,
            #"{"id":"\#(id.uuidString)","center":{"latitude":48.1},"length":100,"width":64,"bearing":37.5}"#,
            #"{"id":"\#(id.uuidString)","center":{"latitude":48.1,"longitude":11.5},"width":64,"bearing":37.5}"#,
            #"{"id":"\#(id.uuidString)","center":{"latitude":48.1,"longitude":11.5},"length":100,"bearing":37.5}"#,
            #"{"id":"\#(id.uuidString)","center":{"latitude":48.1,"longitude":11.5},"length":100,"width":64}"#,
            #"{"id":"\#(id.uuidString)","center":{"latitude":48.1,"longitude":11.5},"length":"100","width":64,"bearing":37.5}"#,
            #"{"id":"kaputt","center":{"latitude":48.1,"longitude":11.5},"length":100,"width":64,"bearing":37.5}"#,
        ]
        for json in variants {
            #expect(throws: (any Error).self, "\(json)") { try decode(json) }
        }
    }

    /// Zuordnung: Einheit und Platz Pflicht, Angriff tolerant (unbekannt/fehlend → nil = nichts wird gespiegelt).
    @Test func assignmentCoding() throws {
        let session = UUID()
        func decode(_ json: String) throws -> PitchAssignment { try JSONDecoder().decode(PitchAssignment.self, from: Data(json.utf8)) }
        let full = try decode(#"{"sessionID":"\#(session.uuidString)","pitchID":"\#(id.uuidString)","attack":"towardB"}"#)
        #expect(full == PitchAssignment(sessionID: session, pitchID: id, attack: .towardB))
        #expect(try decode(#"{"sessionID":"\#(session.uuidString)","pitchID":"\#(id.uuidString)","attack":"links"}"#).attack == nil)
        #expect(try decode(#"{"sessionID":"\#(session.uuidString)","pitchID":"\#(id.uuidString)"}"#).attack == nil)
        #expect(throws: (any Error).self) { try decode(#"{"sessionID":"\#(session.uuidString)"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"pitchID":"\#(id.uuidString)","attack":"towardB"}"#) }
        #expect(try JSONDecoder().decode(PitchAssignment.self, from: JSONEncoder().encode(full)) == full)
    }
}

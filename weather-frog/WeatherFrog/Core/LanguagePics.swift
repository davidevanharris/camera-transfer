import SwiftUI

// Language Animals pictures, drawn in code: the weather signs and a picture for every word that has no animal or
// landscape picture of its own. No picture files and no text in any language: only circles, ellipses, rounded
// rectangles, lines and arcs, in a small fixed set of colours. Every picture sits on its own coloured plate, so it
// looks the same in light and dark.
//
// The same table is in web/js/langpics.js (PICTURES-BEGIN to PICTURES-END must match line for line, apart from the
// quotes round each name; web/tests/test_langpics.py checks). A picture is a list of shapes joined by ";", drawn in
// order on a 100 by 100 square:
//   c cx cy r fill stroke width            a circle
//   e cx cy rx ry fill stroke width        an ellipse
//   r x y w h corner fill stroke width     a rectangle with rounded corners
//   p closed fill stroke width x,y x,y ... a line through points (closed: 1 joins the end to the start)
//   a cx cy r from to stroke width         part of a circle's edge, in degrees clockwise from 3 o'clock
// A colour is a name from the palette, or "-" for none. Line ends and corners are round.

/// One shape of a picture, as the table gives it.
struct LanguagePicShape: Equatable {
    enum Kind: String {
        case circle = "c", ellipse = "e", rect = "r", poly = "p", arc = "a"
    }

    var kind: Kind
    /// The plain numbers after the letter, in the table's order (none for a line through points).
    var numbers: [Double] = []
    var points: [CGPoint] = []
    var closed = false
    /// Colours as 0xRRGGBB; nil for none.
    var fill: UInt32?
    var stroke: UInt32?
    var lineWidth: Double = 0

    /// The shape's outline with every length multiplied by `scale`.
    func path(scale: CGFloat) -> Path {
        var path = Path()
        let n = numbers.map { CGFloat($0) * scale }
        switch kind {
        case .circle:
            guard n.count == 3 else { break }
            path.addEllipse(in: CGRect(x: n[0] - n[2], y: n[1] - n[2], width: n[2] * 2, height: n[2] * 2))
        case .ellipse:
            guard n.count == 4 else { break }
            path.addEllipse(in: CGRect(x: n[0] - n[2], y: n[1] - n[3], width: n[2] * 2, height: n[3] * 2))
        case .rect:
            guard n.count == 5 else { break }
            let box = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
            let corner = min(n[4], min(n[2], n[3]) / 2)
            if corner > 0 {
                path.addRoundedRect(in: box, cornerSize: CGSize(width: corner, height: corner), style: .circular)
            } else {
                path.addRect(box)
            }
        case .poly:
            guard let first = points.first else { break }
            path.move(to: CGPoint(x: first.x * scale, y: first.y * scale))
            for point in points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * scale, y: point.y * scale))
            }
            if closed { path.closeSubpath() }
        case .arc:
            guard n.count == 5 else { break }
            // On screen y runs downwards, so "clockwise: false" is the way a clock's hands turn.
            path.addArc(center: CGPoint(x: n[0], y: n[1]), radius: n[2],
                        startAngle: .degrees(numbers[3]), endAngle: .degrees(numbers[4]), clockwise: false)
        }
        return path
    }
}

enum LanguagePics {
    static let palette: [String: UInt32] = [
        "sky": 0xBFE3F7,
        "day": 0x6FB1E6,
        "night": 0x27355F,
        "storm": 0x5B6B84,
        "mist": 0xC9D3DD,
        "cream": 0xFDF1D3,
        "mint": 0xDCF1DE,
        "blush": 0xFDE3E6,
        "dawn": 0xFDDCAE,
        "white": 0xFFFFFF,
        "ink": 0x2C3442,
        "grey": 0x8D939C,
        "sun": 0xF7B500,
        "moon": 0xFFE9A8,
        "orange": 0xF08A24,
        "red": 0xE24A3B,
        "pink": 0xF48FB1,
        "green": 0x3AA857,
        "dkgreen": 0x1F7A44,
        "blue": 0x2F7FD9,
        "ltblue": 0x8CCDF5,
        "purple": 0x8E5BC4,
        "brown": 0x8A5A38,
        "tan": 0xD9A066,
        "sand": 0xF0CFA0,
    ]

    /// The weather signs: the names an icon such as "wx:sun" may use.
    static let weather: [String] = ["sun", "moon", "star", "cloud", "rain", "snow", "wind", "storm", "fog", "rainbow", "hot", "cold"]

    static let pictures: [String: String] = [
// PICTURES-BEGIN
  "sun": "r 0 0 100 100 0 sky - 0;c 50 50 20 sun - 0;p 0 - sun 6 79,50 89,50;p 0 - sun 6 70.5,70.5 77.6,77.6;p 0 - sun 6 50,79 50,89;p 0 - sun 6 29.5,70.5 22.4,77.6;p 0 - sun 6 21,50 11,50;p 0 - sun 6 29.5,29.5 22.4,22.4;p 0 - sun 6 50,21 50,11;p 0 - sun 6 70.5,29.5 77.6,22.4",
  "moon": "r 0 0 100 100 0 night - 0;c 46 50 26 moon - 0;c 59 41 22 night - 0;p 1 white white 2 74,61 75.8,65.6 80.7,65.8 76.9,68.9 78.1,73.7 74,71 69.9,73.7 71.1,68.9 67.3,65.8 72.2,65.6;c 24 22 2.5 white - 0;c 80 26 2 white - 0",
  "star": "r 0 0 100 100 0 night - 0;p 1 sun sun 2 50,20 58.2,40.7 80.4,42.1 63.3,56.3 68.8,77.9 50,66 31.2,77.9 36.7,56.3 19.6,42.1 41.8,40.7;c 18 22 2.5 white - 0;c 84 30 2 white - 0;c 22 80 2 white - 0",
  "cloud": "r 0 0 100 100 0 sky - 0;c 25 58 18 white - 0;c 49 43 25.5 white - 0;c 74.5 56.5 19.5 white - 0;r 10 55 81 21 10.5 white - 0",
  "rain": "r 0 0 100 100 0 sky - 0;c 28.2 41.2 15.6 white - 0;c 49 28.2 22.1 white - 0;c 71.1 39.9 16.9 white - 0;r 15.2 38.6 70.2 18.2 9.1 white - 0;p 0 - blue 6 30,64 25,80;p 0 - blue 6 50,64 45,80;p 0 - blue 6 70,64 65,80",
  "snow": "r 0 0 100 100 0 day - 0;c 28.2 39.2 15.6 white - 0;c 49 26.2 22.1 white - 0;c 71.1 37.9 16.9 white - 0;r 15.2 36.6 70.2 18.2 9.1 white - 0;c 28 68 5 white - 0;c 50 76 5 white - 0;c 72 68 5 white - 0;c 39 88 4 white - 0;c 61 88 4 white - 0",
  "wind": "r 0 0 100 100 0 sky - 0;p 0 - blue 6 22,36 52,36;a 52 27 9 -150 90 blue 6;p 0 - blue 6 12,54 70,54;a 70 45 9 -150 90 blue 6;p 0 - blue 6 28,70 56,70;a 56 79 9 -90 150 blue 6",
  "storm": "r 0 0 100 100 0 storm - 0;c 28.2 37.2 15.6 mist - 0;c 49 24.2 22.1 mist - 0;c 71.1 35.9 16.9 mist - 0;r 15.2 34.6 70.2 18.2 9.1 mist - 0;p 1 sun sun 2 54,50 36,72 50,72 42,92 66,64 52,64 60,50;p 0 - ltblue 5 24,62 20,76;p 0 - ltblue 5 80,62 76,76",
  "fog": "r 0 0 100 100 0 mist - 0;c 29.8 34.8 14.4 white - 0;c 49 22.8 20.4 white - 0;c 69.4 33.6 15.6 white - 0;r 17.8 32.4 64.8 16.8 8.4 white - 0;p 0 - grey 6 16,60 84,60;p 0 - grey 6 26,74 74,74;p 0 - grey 6 16,88 84,88",
  "rainbow": "r 0 0 100 100 0 sky - 0;a 50 72 38 180 360 red 7;a 50 72 31 180 360 sun 7;a 50 72 24 180 360 green 7;a 50 72 17 180 360 blue 7;c 14 76 9 white - 0;c 26 78 8 white - 0;c 86 76 9 white - 0;c 74 78 8 white - 0",
  "hot": "r 0 0 100 100 0 cream - 0;r 30 12 16 60 8 white ink 3;c 38 76 13 white ink 3;c 38 76 9 red - 0;r 34.5 24 7 52 3.5 red - 0;c 74 34 11 sun - 0;p 0 - sun 4 90,34 96,34;p 0 - sun 4 85.3,45.3 89.6,49.6;p 0 - sun 4 74,50 74,56;p 0 - sun 4 62.7,45.3 58.4,49.6;p 0 - sun 4 58,34 52,34;p 0 - sun 4 62.7,22.7 58.4,18.4;p 0 - sun 4 74,18 74,12;p 0 - sun 4 85.3,22.7 89.6,18.4",
  "cold": "r 0 0 100 100 0 sky - 0;r 30 12 16 60 8 white ink 3;c 38 76 13 white ink 3;c 38 76 9 blue - 0;r 34.5 60 7 16 3.5 blue - 0;p 0 - blue 4 88,34 60,34;p 0 - blue 4 81,46.1 67,21.9;p 0 - blue 4 67,46.1 81,21.9",
  "coat": "r 0 0 100 100 0 cream - 0;p 0 - blue 15 33,32 17,64;p 0 - blue 15 67,32 83,64;p 1 blue blue 6 31,26 69,26 73,84 27,84;p 1 ltblue ltblue 3 40,24 50,38 60,24;p 0 - ltblue 3 50,38 50,86;c 57 50 2.5 ink - 0;c 57 62 2.5 ink - 0;c 57 74 2.5 ink - 0",
  "raincoat": "r 0 0 100 100 0 sky - 0;c 50 22 15 sun - 0;c 50 25 9 sky - 0;p 0 - sun 15 33,32 17,64;p 0 - sun 15 67,32 83,64;p 1 sun sun 6 31,26 69,26 73,84 27,84;p 1 orange orange 3 40,24 50,38 60,24;p 0 - orange 3 50,38 50,86;p 0 - blue 4 12,14 9,24;p 0 - blue 4 88,12 85,22;p 0 - blue 4 90,74 87,84;p 0 - blue 4 12,78 9,88",
  "boots": "r 0 0 100 100 0 cream - 0;r 14 20 18 46 5 green - 0;r 14 50 31 20 9 green - 0;r 12 66 35 7 3 ink - 0;r 14 20 18 7 3 dkgreen - 0;r 54 20 18 46 5 green - 0;r 54 50 31 20 9 green - 0;r 52 66 35 7 3 ink - 0;r 54 20 18 7 3 dkgreen - 0",
  "gloves": "r 0 0 100 100 0 cream - 0;r 16 44 24 30 8 purple - 0;r 16 70 24 9 3 pink - 0;p 0 - purple 6.5 19,48 19,28;p 0 - purple 6.5 25,48 25,23;p 0 - purple 6.5 31,48 31,23;p 0 - purple 6.5 37,48 37,28;p 0 - purple 7 39,60 44.5,51;r 60 44 24 30 8 purple - 0;r 60 70 24 9 3 pink - 0;p 0 - purple 6.5 81,48 81,28;p 0 - purple 6.5 75,48 75,23;p 0 - purple 6.5 69,48 69,23;p 0 - purple 6.5 63,48 63,28;p 0 - purple 7 61,60 55.5,51",
  "shoes": "r 0 0 100 100 0 cream - 0;p 1 red red 6 13,38 13,20 25,20 35,29 50,32 54,38;r 10 38 48 7 3.5 white ink 2.5;p 0 - white 3 27,25 33,20;p 0 - white 3 32,29 38,24;p 1 red red 6 43,76 43,58 55,58 65,67 80,70 84,76;r 40 76 48 7 3.5 white ink 2.5;p 0 - white 3 57,63 63,58;p 0 - white 3 62,67 68,62",
  "head": "r 0 0 100 100 0 cream - 0;c 27 30 12 tan - 0;c 73 30 12 tan - 0;c 50 54 30 tan - 0;c 27 30 6 pink - 0;c 73 30 6 pink - 0;c 39 50 4 ink - 0;c 61 50 4 ink - 0;e 50 61 6 4 ink - 0;a 50 62 10 35 145 ink 3",
  "eyes": "r 0 0 100 100 0 cream - 0;c 50 50 46 tan - 0;c 31 48 17 white - 0;c 69 48 17 white - 0;c 34 50 9 ink - 0;c 66 50 9 ink - 0;c 37 46 3 white - 0;c 69 46 3 white - 0",
  "ears": "r 0 0 100 100 0 cream - 0;c 26 34 21 tan - 0;c 74 34 21 tan - 0;c 26 34 12 pink - 0;c 74 34 12 pink - 0;c 50 70 30 sand - 0",
  "nose": "r 0 0 100 100 0 cream - 0;c 50 46 44 sand - 0;e 50 60 30 24 tan - 0;e 50 50 16 11 ink - 0;e 45 47 4 2.5 white - 0;p 0 - ink 3 50,60 50,70",
  "mouth": "r 0 0 100 100 0 cream - 0;c 50 42 46 tan - 0;e 50 58 28 22 ink - 0;r 18 30 64 28 0 tan - 0;e 50 72 14 8 pink - 0;p 0 - ink 4 22,58 78,58;c 33 26 4.5 ink - 0;c 67 26 4.5 ink - 0",
  "legs": "r 0 0 100 100 0 mint - 0;e 50 12 40 30 blue - 0;e 50 6 26 24 ltblue - 0;p 0 - orange 6 34,38 34,76;p 0 - orange 5 34,76 21,87;p 0 - orange 5 34,76 34,90;p 0 - orange 5 34,76 47,87;p 0 - orange 6 66,38 66,76;p 0 - orange 5 66,76 53,87;p 0 - orange 5 66,76 66,90;p 0 - orange 5 66,76 79,87",
  "tail": "r 0 0 100 100 0 mint - 0;p 0 - brown 11 6,70 6,84;p 0 - brown 11 28,72 28,84;e 5 88 9 5 ink - 0;e 29 88 9 5 ink - 0;a 42 20 40 -8 90 orange 16;e 10 56 34 21 orange - 0;p 0 - brown 6 76.8,16.3 86.8,15.3;p 0 - brown 6 76.1,27.9 85.8,30.1;p 0 - brown 6 71.7,38.5 80.2,43.8;p 0 - brown 6 64,47.2 70.3,55;p 0 - brown 6 54,52.9 57.4,62.3",
  "wings": "r 0 0 100 100 0 day - 0;p 0 - blue 12.5 43,60 28,74;p 0 - white 9.5 43,60 28,74;p 0 - blue 12.5 43,57 17,64;p 0 - white 9.5 43,57 17,64;p 0 - blue 12.5 43,53 9,50;p 0 - white 9.5 43,53 9,50;p 0 - blue 12.5 43,49 5,34;p 0 - white 9.5 43,49 5,34;p 0 - blue 12.5 43,45 5,17;p 0 - white 9.5 43,45 5,17;p 0 - blue 12.5 57,60 72,74;p 0 - white 9.5 57,60 72,74;p 0 - blue 12.5 57,57 83,64;p 0 - white 9.5 57,57 83,64;p 0 - blue 12.5 57,53 91,50;p 0 - white 9.5 57,53 91,50;p 0 - blue 12.5 57,49 95,34;p 0 - white 9.5 57,49 95,34;p 0 - blue 12.5 57,45 95,17;p 0 - white 9.5 57,45 95,17",
  "beak": "r 0 0 100 100 0 sky - 0;c 40 52 28 blue - 0;p 1 orange orange 4 62,40 92,52 62,62;p 0 - brown 2.5 64,52 88,52;c 48 44 6 white - 0;c 50 44 3 ink - 0",
  "fur": "r 0 0 100 100 0 cream - 0;c 50 54 27 brown - 0;p 0 - brown 8 72,54 84.9,62.7;p 0 - brown 8 70.9,60.8 80.5,73.1;p 0 - brown 8 67.8,66.9 73.1,81.6;p 0 - brown 8 62.9,71.8 63.5,87.4;p 0 - brown 8 56.8,74.9 52.5,89.9;p 0 - brown 8 50,76 41.3,88.9;p 0 - brown 8 43.2,74.9 30.9,84.5;p 0 - brown 8 37.1,71.8 22.4,77.1;p 0 - brown 8 32.2,66.9 16.6,67.5;p 0 - brown 8 29.1,60.8 14.1,56.5;p 0 - brown 8 28,54 15.1,45.3;p 0 - brown 8 29.1,47.2 19.5,34.9;p 0 - brown 8 32.2,41.1 26.9,26.4;p 0 - brown 8 37.1,36.2 36.5,20.6;p 0 - brown 8 43.2,33.1 47.5,18.1;p 0 - brown 8 50,32 58.7,19.1;p 0 - brown 8 56.8,33.1 69.1,23.5;p 0 - brown 8 62.9,36.2 77.6,30.9;p 0 - brown 8 67.8,41.1 83.4,40.5;p 0 - brown 8 70.9,47.2 85.9,51.5;a 30 44 7 20 100 tan 3.5;a 46 30 7 20 100 tan 3.5;a 64 36 7 20 100 tan 3.5;a 26 62 7 20 100 tan 3.5;a 70 58 7 20 100 tan 3.5;a 38 70 7 20 100 tan 3.5;a 58 72 7 20 100 tan 3.5;c 42 54 3.5 ink - 0;c 58 54 3.5 ink - 0;e 50 62 4 3 ink - 0",
  "leaf": "r 0 0 100 100 0 mint - 0;p 1 green green 8 26,74 23,52 33,33 52,23 77,23 77,48 67,67 48,77;p 0 - dkgreen 4 16,84 70,30;p 0 - dkgreen 3 40,60 40,44;p 0 - dkgreen 3 40,60 56,60;p 0 - dkgreen 3 54,46 54,34;p 0 - dkgreen 3 54,46 66,46",
  "flower": "r 0 0 100 100 0 mint - 0;p 0 - dkgreen 5 50,92 50,52;e 38 78 10 5 green - 0;e 62 70 10 5 green - 0;c 50 23 11 pink - 0;c 64.3 33.4 11 pink - 0;c 58.8 50.1 11 pink - 0;c 41.2 50.1 11 pink - 0;c 35.7 33.4 11 pink - 0;c 50 38 9 sun - 0",
  "sky": "r 0 0 100 100 0 day - 0;c 80 20 15 sun - 0;c 21.6 43.6 10.8 white - 0;c 36 34.6 15.3 white - 0;c 51.3 42.7 11.7 white - 0;r 12.6 41.8 48.6 12.6 6.3 white - 0;c 50.8 74.8 8.4 white - 0;c 62 67.8 11.9 white - 0;c 73.9 74.1 9.1 white - 0;r 43.8 73.4 37.8 9.8 4.9 white - 0;p 0 - ink 2.5 14,74 20,68 26,74;p 0 - ink 2.5 28,84 33,79 38,84",
  "hi": "r 0 0 100 100 0 blush - 0;c 50 58 19 tan - 0;c 30 42 8 tan - 0;c 30 42 4 pink - 0;c 43 31 8 tan - 0;c 43 31 4 pink - 0;c 57 31 8 tan - 0;c 57 31 4 pink - 0;c 70 42 8 tan - 0;c 70 42 4 pink - 0;e 50 60 10 8 pink - 0;a 50 50 34 155 195 ink 4;a 50 50 43 162 188 ink 4;a 50 50 34 -15 25 ink 4;a 50 50 43 -8 18 ink 4",
  "bye": "r 0 0 100 100 0 sky - 0;r 0 64 100 36 0 green - 0;p 1 sand sand 2 22,100 70,100 52,64 40,64;p 0 - tan 10 38,76 38,88;p 0 - tan 10 54,76 54,88;p 0 - tan 8 33,52 26,66;p 0 - tan 8 59,52 75,34;c 76 32 7 tan - 0;e 46 60 17 19 tan - 0;c 46 72 4.5 sand - 0;c 35 21 6.5 tan - 0;c 57 21 6.5 tan - 0;c 46 32 15 tan - 0;a 76 32 13 -60 10 ink 3.5;a 76 32 20 -50 0 ink 3.5",
  "please": "r 0 0 100 100 0 blush - 0;p 0 - blue 22 35,84 32,98;p 0 - blue 22 65,84 68,98;p 0 - tan 17 45.5,24 38,70;p 0 - sand 17 54.5,24 62,70;p 0 - brown 2.5 50,20 50,76;p 1 sun sun 2 82,14 84.1,19.2 89.6,19.5 85.3,23.1 86.7,28.5 82,25.5 77.3,28.5 78.7,23.1 74.4,19.5 79.9,19.2;p 1 sun sun 2 16,20 17.5,24 21.7,24.1 18.4,26.8 19.5,30.9 16,28.5 12.5,30.9 13.6,26.8 10.3,24.1 14.5,24",
  "thanks": "r 0 0 100 100 0 cream - 0;r 12 14 76 56 18 white ink 3;p 1 white ink 3 30,68 26,88 46,69;r 27 60 22 9 0 white - 0;c 42 34.2 9.2 red - 0;c 58 34.2 9.2 red - 0;p 1 red red 2.3 33.9,38.9 66.1,38.9 50,57.2",
  "welcome": "r 0 0 100 100 0 mint - 0;r 32 14 44 74 5 moon brown 6;p 1 brown brown 4 32,14 12,24 12,94 32,88;c 18 58 3 sun - 0;r 26 88 56 8 4 orange - 0;c 47 41 8 red - 0;c 61 41 8 red - 0;p 1 red red 2 40,45 68,45 54,61",
  "yes": "r 0 0 100 100 0 mint - 0;c 50 50 34 green - 0;p 0 - white 9 33,52 45,64 68,38",
  "no": "r 0 0 100 100 0 blush - 0;c 50 50 34 red - 0;p 0 - white 9 37,37 63,63;p 0 - white 9 63,37 37,63",
  "goodmorning": "r 0 0 100 100 0 dawn - 0;c 50 66 22 sun - 0;p 0 - orange 6 20.1,58 9.4,55.1;p 0 - orange 6 26.3,46.1 17.8,39;p 0 - orange 6 36.9,37.9 32.3,27.9;p 0 - orange 6 50,35 50,24;p 0 - orange 6 63.1,37.9 67.7,27.9;p 0 - orange 6 73.7,46.1 82.2,39;p 0 - orange 6 79.9,58 90.6,55.1;e 50 104 80 40 green - 0",
  "goodnight": "r 0 0 100 100 0 night - 0;c 60 36 20 moon - 0;c 70 29 17 night - 0;p 1 white white 2 24,19 25.8,23.6 30.7,23.8 26.9,26.9 28.1,31.7 24,29 19.9,31.7 21.1,26.9 17.3,23.8 22.2,23.6;p 1 white white 2 82,55 83.2,58.4 86.8,58.5 83.9,60.6 84.9,64 82,62 79.1,64 80.1,60.6 77.2,58.5 80.8,58.4;c 40 14 2 white - 0;c 16 54 2 white - 0;e 50 106 80 36 storm - 0;r 26 68 48 14 7 ltblue - 0;c 34 66 7 white - 0",
  "seeyou": "r 0 0 100 100 0 day - 0;c 18 30 10 sun - 0;p 0 - sun 3 32,30 36,30;p 0 - sun 3 25,42.1 27,45.6;p 0 - sun 3 11,42.1 9,45.6;p 0 - sun 3 4,30 0,30;p 0 - sun 3 11,17.9 9,14.4;p 0 - sun 3 25,17.9 27,14.4;c 82 30 11 moon - 0;c 87 26 9 day - 0;c 31 17.1 2.4 white - 0;c 40.2 13.3 2.4 white - 0;c 50 12 2.4 white - 0;c 59.8 13.3 2.4 white - 0;c 69 17.1 2.4 white - 0;c 27 76.8 11.4 tan - 0;c 15 67.2 4.8 tan - 0;c 15 67.2 2.4 pink - 0;c 22.8 60.6 4.8 tan - 0;c 22.8 60.6 2.4 pink - 0;c 31.2 60.6 4.8 tan - 0;c 31.2 60.6 2.4 pink - 0;c 39 67.2 4.8 tan - 0;c 39 67.2 2.4 pink - 0;e 27 78 6 4.8 pink - 0;c 73 76.8 11.4 tan - 0;c 61 67.2 4.8 tan - 0;c 61 67.2 2.4 pink - 0;c 68.8 60.6 4.8 tan - 0;c 68.8 60.6 2.4 pink - 0;c 77.2 60.6 4.8 tan - 0;c 77.2 60.6 2.4 pink - 0;c 85 67.2 4.8 tan - 0;c 85 67.2 2.4 pink - 0;e 73 78 6 4.8 pink - 0",
// PICTURES-END
    ]

    /// Every picture's shapes, read once.
    static let parsed: [String: [LanguagePicShape]] = pictures.mapValues { parse($0) }

    /// "pic:leaf" or "wx:sun": the picture's name, or nil when there is no such picture.
    static func name(for icon: String) -> String? {
        let parts = icon.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, pictures[parts[1]] != nil else { return nil }
        if parts[0] == "wx" { return weather.contains(parts[1]) ? parts[1] : nil }
        return parts[0] == "pic" ? parts[1] : nil
    }

    static func shapes(_ name: String) -> [LanguagePicShape] {
        parsed[name] ?? []
    }

    /// Reads one picture. A shape that is not written as the table says is left out; it never stops the rest.
    static func parse(_ text: String) -> [LanguagePicShape] {
        var result: [LanguagePicShape] = []
        for piece in text.split(separator: ";") {
            let t = piece.split(separator: " ").map(String.init)
            guard let letter = t.first, let kind = LanguagePicShape.Kind(rawValue: letter) else { continue }
            var shape = LanguagePicShape(kind: kind)
            switch kind {
            case .poly:
                guard t.count >= 7, let width = Double(t[4]) else { continue }
                shape.closed = t[1] == "1"
                shape.fill = palette[t[2]]
                shape.stroke = palette[t[3]]
                shape.lineWidth = width
                for pair in t[5...] {
                    let xy = pair.split(separator: ",").compactMap { Double($0) }
                    guard xy.count == 2 else { continue }
                    shape.points.append(CGPoint(x: xy[0], y: xy[1]))
                }
                guard shape.points.count >= 2 else { continue }
            case .arc:
                let numbers = t.dropFirst().prefix(5).compactMap { Double($0) }
                guard t.count == 8, numbers.count == 5, let width = Double(t[7]) else { continue }
                shape.numbers = numbers
                shape.stroke = palette[t[6]]
                shape.lineWidth = width
            case .circle, .ellipse, .rect:
                let count = kind == .circle ? 3 : (kind == .ellipse ? 4 : 5)
                let numbers = t.dropFirst().prefix(count).compactMap { Double($0) }
                guard t.count == count + 4, numbers.count == count, let width = Double(t[count + 3]) else { continue }
                shape.numbers = numbers
                shape.fill = palette[t[count + 1]]
                shape.stroke = palette[t[count + 2]]
                shape.lineWidth = width
            }
            result.append(shape)
        }
        return result
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// One picture, drawn to fill the square it is given, with rounded corners. It is decoration: the word beside it
/// carries the meaning, so VoiceOver passes over it. A name with no picture draws nothing.
struct LanguagePic: View {
    var name: String

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let scale = side / 100
            context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.clip(to: Path(roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerRadius: side * 0.22))
            for shape in LanguagePics.shapes(name) {
                let path = shape.path(scale: scale)
                if let fill = shape.fill {
                    context.fill(path, with: .color(LanguagePics.color(fill)))
                }
                if let stroke = shape.stroke, shape.lineWidth > 0 {
                    context.stroke(path, with: .color(LanguagePics.color(stroke)),
                                   style: StrokeStyle(lineWidth: CGFloat(shape.lineWidth) * scale, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

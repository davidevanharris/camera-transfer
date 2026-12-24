import Foundation

/// The words of "Privacy and your child", the plain page a grown-up opens from Settings.
///
/// Every sentence here is backed by the code named beside it. Change the code and these words together.
/// The page claims no certificate or approval of any kind, and it has no links.
enum PrivacyPage {
    static let title = "Privacy and your child"

    struct Part: Identifiable, Equatable {
        /// Empty for the opening paragraph.
        var heading: String
        var paragraphs: [String] = []
        var points: [String] = []
        /// Paragraphs that come after the points.
        var closing: [String] = []

        var id: String { heading }
    }

    static let parts: [Part] = [
        Part(heading: "",
             paragraphs: ["Weather Frog is made for children. It has no accounts, no ads and no tracking. Nobody signs in, and the app never asks for a child's name, age or anything else about them."]),

        // AppModel (UserDefaults), WeatherService.cacheURL / TodayVsUsual / AnimalHomeWeather (the caches folder),
        // AnimalAlbum, LookOutsideDiary, LanguageWordsStore, LangProgressStore.
        Part(heading: "What is kept on this device",
             paragraphs: ["The app keeps these in its own storage on this device, and nowhere else:"],
             points: [
                "The places you added, and which one is chosen.",
                "Your settings: units, art style, movement, the order of the cards, the activities on Plan, and whether the morning forecast and speaking practice are on.",
                "The last forecast for each place, so the app still opens without the internet.",
                "The animals and secret spots your child has found, and the Look Outside diary.",
                "In Language Animals: the chosen language, the words your child has met, and how their practice is going.",
                "In Geography Animals: the age or grade chosen, the parts explored, and the stamps collected.",
             ],
             closing: [
                "A grown-up can clear the language words and the diary in Settings. Deleting the app removes everything.",
                "If you have an Apple Watch with Weather Frog on it, the phone passes it the name of the place it last showed, where that place is (rounded to about 1 kilometre) and your units. That goes from one of your devices to the other.",
                "The morning forecast message is made on this device from the last forecast the app got.",
             ]),

        // WeatherService (every request the app makes for weather), RadarView (radar squares, Apple's map),
        // LocationManager (Apple names the place), AnimalViews (photos in Learn more).
        Part(heading: "What the app asks the internet for",
             paragraphs: ["To show the weather, the app asks a few free services for it. Each one is sent only what it needs to answer:"],
             points: [
                "Open-Meteo, for the forecast, air quality and pollen. It is sent where the chosen place is on the map (latitude and longitude), your units, and which weather values are wanted. If you use your own location, it is rounded to about 1 kilometre first. Open-Meteo is also asked for the usual temperatures at that place, for the weather where today's animals live, and for the temperature, wind and air maps on Radar (points across the part of the map on screen). When you search for a place, the name you type is sent to Open-Meteo's place search.",
                "The US National Weather Service, for official warnings. It is sent where the chosen place is on the map, and only for places in or near the United States.",
                "RainViewer, for the rain radar. The app asks for the list of recent radar pictures, then for the map squares that cover the part of the map on screen.",
                "Apple, to name the place when you use your own location, and to draw the map on Radar.",
                "Wikimedia Commons, for real photos of an animal, only when Learn more is opened.",
             ],
             closing: [
                "The app puts no name, account or identifying number in any of these requests. As with everything on the internet, each service can see the internet address a request came from, and that it came from this app.",
                "Language Animals asks the internet for nothing. Its words and pictures are inside the app.",
                "A grown-up can share today's forecast as a few lines of text from Settings. It goes only where the grown-up sends it.",
                "A few screens have links to other websites, such as the sources in Learn more. A link opens only after a question for grown-ups, and those websites have their own privacy rules. This page and Language Animals have no links.",
             ]),

        // SpeechCoach (speakingEnabled, requiresOnDeviceRecognition, recording in memory only), LangSettings.mic (false until set).
        Part(heading: "The microphone",
             paragraphs: ["The microphone is off. It stays off until a grown-up turns speaking practice on. This device then asks for permission too. After that the app listens only while your child is taking a turn at saying a word. Your child's voice is checked on this device. It is never saved and never sent anywhere."]),

        // LanguageSpeaker, LangPlusContext, ReadItToMe: AVSpeechSynthesizer with the voices installed on the device.
        Part(heading: "The voices",
             paragraphs: ["Words are spoken by the voices that are already on this device. The app does not send words away to be spoken. If the device has no voice for a language, the app shows how to say the word instead."]),
    ]

    /// The whole page as one text, for tests and for searching.
    static var allText: String {
        parts.map { ([$0.heading] + $0.paragraphs + $0.points + $0.closing).filter { !$0.isEmpty }.joined(separator: "\n") }
            .joined(separator: "\n")
    }
}

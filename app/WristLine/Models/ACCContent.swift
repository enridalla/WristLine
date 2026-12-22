import Foundation

struct ACCTrack: Identifiable, Hashable {
    /// Stable identifier, also used for the maps in track_maps.json.
    let id: String
    let name: String
    /// Key of the track in wristline_model.json.
    let modelKey: String

    init(_ id: String, _ name: String, modelKey: String? = nil) {
        self.id = id
        self.name = name
        self.modelKey = modelKey ?? id
    }
}

/// Sessions store the full name, brand, model and year are only for display.
struct ACCCar: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String

    init(_ id: String, _ name: String, _ category: String) {
        self.id = id
        self.name = name
        self.category = category
    }

    /// Manufacturer, e.g. Ferrari.
    var brand: String {
        if name.hasPrefix("Emil Frey Jaguar") { return "Jaguar" }
        if name.hasPrefix("Reiter Engineering") { return "Reiter" }
        return ACCContent.brands.first { name.hasPrefix($0) } ?? name
    }

    /// Model without brand and year, e.g. 296.
    var model: String {
        if name.hasPrefix("Emil Frey Jaguar") { return "Emil Frey" }
        var rest = name
        if let prefix = ACCContent.brands.first(where: { name.hasPrefix($0) }) {
            rest = String(name.dropFirst(prefix.count))
        }
        if !year.isEmpty { rest = rest.replacingOccurrences(of: year, with: "") }
        rest = rest.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("Mercedes-AMG") {
            // "Mercedes-AMG Evo 2020" in GT3 becomes "AMG GT3 Evo"
            let extra = rest == category ? "" : rest
            return extra.isEmpty ? "AMG \(category)" : "AMG \(category) \(extra)"
        }
        return rest.isEmpty ? brand : rest
    }

    var year: String {
        guard let last = name.split(separator: " ").last, last.count == 4, Int(last) != nil else { return "" }
        return String(last)
    }
}

/// Sessions store the track and car names, changing them here breaks the link.
enum ACCContent {
    static let tracks: [ACCTrack] = [
        .init("nordschleife", "Nürburgring Nordschleife"),
        .init("barcelona", "Barcelona"),
        .init("brands-hatch", "Brands Hatch"),
        .init("hungaroring", "Hungaroring"),
        .init("misano", "Misano"),
        .init("monza", "Monza"),
        // Not a typo, this is the key in the model.
        .init("nurburgring-gp", "Nürburgring GP", modelKey: "nurgburgring"),
        .init("paul-ricard", "Paul Ricard"),
        .init("silverstone", "Silverstone"),
        .init("spa", "Spa-Francorchamps"),
        .init("zandvoort", "Zandvoort"),
        .init("zolder", "Zolder"),
        .init("imola", "Imola"),
        .init("oulton-park", "Oulton Park"),
        .init("snetterton", "Snetterton"),
        .init("donington", "Donington Park"),
        .init("mount-panorama", "Mount Panorama"),
        .init("laguna-seca", "Laguna Seca"),
        .init("suzuka", "Suzuka"),
        .init("kyalami", "Kyalami"),
        .init("indianapolis", "Indianapolis"),
        .init("watkins-glen", "Watkins Glen"),
        .init("cota", "Circuit of the Americas"),
        .init("valencia", "Valencia"),
        .init("red-bull-ring", "Red Bull Ring", modelKey: "redbull-ring")
    ]

    static let categories = ["GT3", "GT4", "GT2", "GTC", "TCX"]

    static let cars: [ACCCar] = [
        // GT3
        .init("aston-v12-gt3", "Aston Martin V12 Vantage 2013", "GT3"),
        .init("aston-v8-gt3", "Aston Martin V8 Vantage 2019", "GT3"),
        .init("audi-r8-2015-gt3", "Audi R8 LMS 2015", "GT3"),
        .init("audi-r8-evo-gt3", "Audi R8 LMS Evo 2019", "GT3"),
        .init("audi-r8-evo2-gt3", "Audi R8 LMS Evo II 2022", "GT3"),
        .init("bentley-2015-gt3", "Bentley Continental 2015", "GT3"),
        .init("bentley-2018-gt3", "Bentley Continental 2018", "GT3"),
        .init("bmw-m6-gt3", "BMW M6 2017", "GT3"),
        .init("bmw-m4-gt3", "BMW M4 2021", "GT3"),
        .init("jaguar-gt3", "Emil Frey Jaguar 2012", "GT3"),
        .init("ford-mustang-gt3", "Ford Mustang", "GT3"),
        .init("ferrari-488-gt3", "Ferrari 488 2018", "GT3"),
        .init("ferrari-488-evo-gt3", "Ferrari 488 Evo 2020", "GT3"),
        .init("ferrari-296-gt3", "Ferrari 296 2023", "GT3"),
        .init("honda-nsx-gt3", "Honda NSX 2017", "GT3"),
        .init("honda-nsx-evo-gt3", "Honda NSX Evo 2019", "GT3"),
        .init("lamborghini-huracan-gt3", "Lamborghini Huracán 2015", "GT3"),
        .init("lamborghini-huracan-evo-gt3", "Lamborghini Huracán Evo 2019", "GT3"),
        .init("lamborghini-huracan-evo2-gt3", "Lamborghini Huracán Evo2 2023", "GT3"),
        .init("lexus-rcf-gt3", "Lexus RC F 2016", "GT3"),
        .init("mclaren-650s-gt3", "McLaren 650S 2015", "GT3"),
        .init("mclaren-720s-gt3", "McLaren 720S 2019", "GT3"),
        .init("mclaren-720s-evo-gt3", "McLaren 720S Evo 2023", "GT3"),
        .init("mercedes-amg-gt3", "Mercedes-AMG 2015", "GT3"),
        .init("mercedes-amg-evo-gt3", "Mercedes-AMG Evo 2020", "GT3"),
        .init("nissan-gtr-2015-gt3", "Nissan GT-R Nismo 2015", "GT3"),
        .init("nissan-gtr-2018-gt3", "Nissan GT-R Nismo 2018", "GT3"),
        .init("porsche-911-gt3r-2018", "Porsche 911 GT3 R 2018", "GT3"),
        .init("porsche-911-ii-gt3r", "Porsche 911 II GT3 R 2019", "GT3"),
        .init("porsche-992-gt3r", "Porsche 992 GT3 R 2023", "GT3"),
        .init("reiter-rex-gt3", "Reiter Engineering R-EX 2017", "GT3"),

        // GT4
        .init("alpine-a110-gt4", "Alpine A110 2018", "GT4"),
        .init("aston-vantage-gt4", "Aston Martin V8 Vantage 2018", "GT4"),
        .init("audi-r8-gt4", "Audi R8 LMS 2018", "GT4"),
        .init("bmw-m4-gt4", "BMW M4 2018", "GT4"),
        .init("camaro-gt4", "Chevrolet Camaro R 2017", "GT4"),
        .init("ginetta-g55-gt4", "Ginetta G55 2012", "GT4"),
        .init("ktm-xbow-gt4", "KTM X-Bow 2016", "GT4"),
        .init("maserati-granturismo-gt4", "Maserati GranTurismo MC 2016", "GT4"),
        .init("mclaren-570s-gt4", "McLaren 570S 2016", "GT4"),
        .init("mercedes-amg-gt4", "Mercedes-AMG 2016", "GT4"),
        .init("porsche-cayman-gt4", "Porsche 718 Cayman Clubsport 2019", "GT4"),

        // GT2
        .init("audi-r8-gt2", "Audi R8 LMS GT2", "GT2"),
        .init("ktm-xbow-gt2", "KTM X-Bow GT2", "GT2"),
        .init("maserati-mc20-gt2", "Maserati MC20 GT2", "GT2"),
        .init("mercedes-amg-gt2", "Mercedes-AMG GT2", "GT2"),
        .init("porsche-991-gt2", "Porsche 991 II GT2 RS CS Evo", "GT2"),
        .init("porsche-935-gt2", "Porsche 935", "GT2"),

        // GTC
        .init("ferrari-488-challenge", "Ferrari 488 Challenge Evo 2020", "GTC"),
        .init("lamborghini-st", "Lamborghini Huracán Super Trofeo 2015", "GTC"),
        .init("lamborghini-st-evo2", "Lamborghini Huracán Super Trofeo Evo2 2021", "GTC"),
        .init("porsche-911-cup", "Porsche 911 II GT3 Cup 2017", "GTC"),
        .init("porsche-992-cup", "Porsche 911 GT3 Cup 992 2021", "GTC"),

        // TCX
        .init("bmw-m2-csx", "BMW M2 CS 2020", "TCX")
    ]

    /// Brands in the car names, longest first so Aston Martin wins over Aston.
    static let brands = ["Reiter Engineering", "Mercedes-AMG", "Aston Martin", "Emil Frey Jaguar",
                         "Lamborghini", "Chevrolet", "Maserati", "McLaren", "Bentley", "Ferrari", "Ginetta",
                         "Porsche", "Alpine", "Nissan", "Honda", "Lexus", "Audi", "Ford", "BMW", "KTM"]

    static let defaultCar = cars.first { $0.id == "ferrari-296-gt3" }!

    static func car(named name: String) -> ACCCar? {
        cars.first { $0.name == name }
    }

    static func track(named name: String) -> ACCTrack? {
        tracks.first { $0.name == name }
    }
}

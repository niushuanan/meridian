import Foundation
import CoreGraphics

/// One start point, then control, control, end for each cubic in screen coordinates.
struct SpriteCurve {
    var points: [CGPoint]

    func append(to path: CGMutablePath) {
        path.move(to: points[0])
        for end in stride(from: 3, to: points.count, by: 3) {
            path.addCurve(to: points[end], control1: points[end - 2], control2: points[end - 1])
        }
        path.closeSubpath()
    }

    func sample(_ steps: Int, _ visit: (CGPoint) -> Void) {
        for index in stride(from: 0, to: points.count - 1, by: 3) {
            let a = points[index], b = points[index + 1], c = points[index + 2], d = points[index + 3]
            for step in 0..<steps {
                let t = CGFloat(step) / CGFloat(steps), u = 1 - t
                let p = u * u * u, q = 3 * u * u * t, r = 3 * u * t * t, s = t * t * t
                visit(CGPoint(x: p * a.x + q * b.x + r * c.x + s * d.x,
                              y: p * a.y + q * b.y + r * c.y + s * d.y))
            }
        }
    }
}

enum CloudGeometry {
    // Ceramic cloud. Each row describes one cubic at design radius 100.
    static let contour: SpriteCurve = {
        let coordinates: [Double] = [
            103.788, -7.624,
             105.246,   -4.278,  106.380,   -0.787,  107.157,    2.779,
             107.933,    6.346,  108.362,    9.990,  108.427,   13.640,
             108.492,   17.289,  108.200,   20.946,  107.551,   24.538,
             106.902,   28.130,  105.900,   31.658,  104.562,   35.055,
             103.225,   38.451,  101.552,   41.715,   99.576,   44.785,
              97.601,   47.854,   95.322,   50.728,   92.785,   53.353,
              90.249,   55.978,   87.450,   58.350,   84.450,   60.429,
              81.450,   62.508,   78.240,   64.288,   74.892,   65.741,
              71.543,   67.194,   68.046,   68.312,   64.478,   69.083,
              60.910,   69.854,   56.470,   69.082,   53.610,   70.324,
              50.750,   71.566,   49.191,   74.892,   46.731,   76.948,
              44.272,   79.004,   41.658,   80.909,   38.903,   82.612,
              36.149,   84.314,   33.260,   85.826,   30.266,   87.119,
              27.273,   88.412,   24.177,   89.491,   21.012,   90.336,
              17.848,   91.182,   14.616,   91.797,   11.355,   92.170,
               8.095,   92.543,    4.805,   92.676,    1.527,   92.567,
              -1.752,   92.458,   -5.020,   92.105,   -8.238,   91.519,
             -11.456,   90.932,  -14.624,   90.108,  -17.706,   89.064,
             -20.788,   88.020,  -23.782,   86.750,  -26.656,   85.283,
             -29.531,   83.815,  -32.262,   82.085,  -34.891,   80.295,
             -37.520,   78.505,  -39.435,   75.480,  -42.408,   74.572,
             -45.381,   73.664,  -49.700,   74.859,  -53.346,   74.498,
             -56.992,   74.137,  -60.625,   73.449,  -64.166,   72.422,
             -67.708,   71.396,  -71.170,   70.047,  -74.479,   68.381,
             -77.788,   66.715,  -80.953,   64.744,  -83.909,   62.491,
             -86.865,   60.238,  -89.619,   57.710,  -92.114,   54.944,
             -94.608,   52.179,  -96.850,   49.180,  -98.793,   45.998,
            -100.736,   42.816, -102.384,   39.451, -103.706,   35.965,
            -105.028,   32.478, -106.023,   28.867, -106.678,   25.199,
            -107.333,   21.531, -107.641,   17.803, -107.608,   14.084,
            -107.575,   10.365, -107.190,    6.652, -106.474,    3.013,
            -105.759,   -0.626, -104.699,   -4.193, -103.334,   -7.624,
            -101.969,  -11.056, -100.280,  -14.352,  -98.322,  -17.459,
             -96.365,  -20.565,  -94.116,  -23.479,  -91.647,  -26.158,
             -89.178,  -28.836,  -85.736,  -31.054,  -83.582,  -33.442,
             -81.427,  -35.829,  -79.572,  -38.142,  -78.655,  -40.837,
             -77.739,  -43.531,  -78.414,  -47.012,  -77.886,  -50.071,
             -77.359,  -53.131,  -76.568,  -56.159,  -75.511,  -59.099,
             -74.453,  -62.039,  -73.138,  -64.896,  -71.576,  -67.618,
             -70.015,  -70.340,  -68.212,  -72.931,  -66.192,  -75.343,
             -64.172,  -77.755,  -61.938,  -79.992,  -59.524,  -82.014,
             -57.109,  -84.036,  -54.515,  -85.844,  -51.784,  -87.410,
             -49.054,  -88.975,  -46.186,  -90.296,  -43.229,  -91.357,
             -40.273,  -92.417,  -37.226,  -93.211,  -34.142,  -93.735,
             -31.058,  -94.260,  -27.933,  -94.507,  -24.823,  -94.487,
             -21.713,  -94.467,  -18.613,  -94.168,  -15.578,  -93.615,
             -12.543,  -93.063,   -9.568,  -92.239,   -6.704,  -91.186,
              -3.839,  -90.133,   -1.082,  -88.828,    1.527,  -87.327,
               4.135,  -85.825,    6.538,  -83.531,    8.874,  -82.220,
              11.209,  -80.910,   13.371,  -79.459,   15.817,  -79.468,
              18.263,  -79.478,   21.274,  -81.504,   24.133,  -82.146,
              26.991,  -82.789,   29.924,  -83.187,   32.876,  -83.309,
              35.828,  -83.430,   38.805,  -83.292,   41.749,  -82.876,
              44.693,  -82.460,   47.611,  -81.780,   50.443,  -80.833,
              53.276,  -79.887,   56.030,  -78.682,   58.651,  -77.231,
              61.272,  -75.780,   63.765,  -74.088,   66.082,  -72.180,
              68.399,  -70.271,   70.542,  -68.149,   72.473,  -65.848,
              74.403,  -63.547,   76.121,  -61.068,   77.599,  -58.454,
              79.076,  -55.840,   80.310,  -53.090,   81.284,  -50.255,
              82.257,  -47.420,   82.966,  -44.497,   83.406,  -41.540,
              83.846,  -38.583,   82.616,  -35.167,   83.905,  -32.614,
              85.194,  -30.061,   88.913,  -28.062,   91.346,  -25.491,
              93.779,  -22.919,   96.365,  -20.168,   98.449,  -17.170,
             100.534,  -14.173,  102.330,  -10.971,  103.788,   -7.624,
        ]
        return SpriteCurve(points: stride(from: 0, to: coordinates.count, by: 2).map {
            CGPoint(x: coordinates[$0] / 100, y: coordinates[$0 + 1] / 100)
        })
    }()

    @MainActor static let outline: CGPath = {
        let path = CGMutablePath()
        contour.append(to: path)
        return path
    }()

    static let vertices: [CGPoint] = {
        var vertices = [CGPoint]()
        contour.sample(12) { vertices.append($0) }
        return vertices
    }()

    struct Radius {
        let outer: Double
        let inset: Double
    }

    // Intersect each ray with the outline and the 0.202-radius clearance discs at its vertices.
    static let profile: [Radius] = (0..<512).map { index in
        let angle = Double(index) * .pi / 256
        let x = cos(angle), y = sin(angle)
        let last = vertices.last!
        var along = last.x * x + last.y * y, across = last.x * y - last.y * x
        var outer = 0.0, inset = Double.infinity
        for p in vertices {
            let a = p.x * x + p.y * y
            let c = p.x * y - p.y * x
            if c * across <= 0 && c != across {
                outer = max(outer, a + c / (c - across) * (along - a))
            }
            if a > 0 && abs(c) < 0.202 {
                inset = min(inset, a - sqrt(0.202 * 0.202 - c * c))
            }
            along = a
            across = c
        }
        return Radius(outer: outer, inset: inset)
    }

    static func eyeLimit(_ point: CGPoint) -> Double {
        let angle = atan2(point.y, point.x) * 256 / .pi
        let i = Int(floor(angle))
        let a = profile[i & 511].inset, b = profile[(i + 1) & 511].inset
        return a + (b - a) * (angle - Double(i))
    }

    static func placement(_ pose: SpritePose) -> CGAffineTransform {
        let x = pose.scale * (1 + pose.squash), y = pose.scale / (1 + pose.squash)
        let rotated = CGAffineTransform(rotationAngle: pose.turn * .pi / 180).scaledBy(x: x, y: y)
        var foot = 0.0, reach = 0.0
        for point in vertices {
            let p = point.applying(rotated)
            foot = max(foot, p.y)
            reach = max(reach, max(abs(p.x), abs(p.y)))
        }
        var result = rotated
        result.tx = pose.x
        result.ty = pose.y + (0.926 - foot) * pose.ground
        // A single uniform correction keeps the animated area ratio and leaves room for the glaze.
        let available = 1.46 - max(abs(result.tx), abs(result.ty))
        if available < reach { result = result.scaledBy(x: available / reach, y: available / reach) }
        return result
    }
}

// For docs/film.sh. Gets the pictures of the film in order. Prints one line for each picture that is different from
// the one before: number, picture, how many times it repeats, and the area (x, y, width, height) that holds every
// changed pixel. x and y are even, as WebP needs.
import CoreGraphics
import Foundation
import ImageIO

let files = Array(CommandLine.arguments.dropFirst())

func pixels(_ file: String) -> (width: Int, height: Int, data: [UInt32]) {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("cannot read \(file)") }
    let width = image.width, height = image.height
    var data = [UInt32](repeating: 0, count: width * height)
    data.withUnsafeMutableBytes { bytes in
        CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return (width, height, data)
}

var lines: [(file: String, times: Int, area: String)] = []
var last: [UInt32] = []
for file in files {
    autoreleasepool {
        let (width, height, data) = pixels(file)
        var left = width, top = height, right = -1, bottom = -1
        if last.isEmpty {
            (left, top, right, bottom) = (0, 0, width - 1, height - 1)
        } else {
            data.withUnsafeBufferPointer { new in
                last.withUnsafeBufferPointer { old in
                    for y in 0..<height {
                        let row = y * width
                        if memcmp(new.baseAddress! + row, old.baseAddress! + row, width * 4) == 0 { continue }
                        top = min(top, y)
                        bottom = y
                        var from = 0, to = width - 1
                        while new[row + from] == old[row + from] { from += 1 }
                        while new[row + to] == old[row + to] { to -= 1 }
                        left = min(left, from)
                        right = max(right, to)
                    }
                }
            }
        }
        last = data
        if right < 0 {
            lines[lines.count - 1].times += 1
        } else {
            left &= ~1
            top &= ~1
            lines.append((file, 1, "\(left) \(top) \(right + 1 - left) \(bottom + 1 - top)"))
        }
    }
}
for (number, line) in lines.enumerated() { print(number, line.file, line.times, line.area) }

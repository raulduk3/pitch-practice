import Foundation

/// A radix-2 transform on separate real and imaginary parts. The inverse has no 1/N factor.
struct FFT: Sendable {
    let size: Int
    private let cosines: [Double]
    private let sines: [Double]
    private let reversed: [Int]

    init(size: Int) {
        precondition(size > 1 && size & (size - 1) == 0, "the size must be a power of 2")
        self.size = size
        let bits = size.trailingZeroBitCount
        cosines = (0..<size / 2).map { cos(2 * Double.pi * Double($0) / Double(size)) }
        sines = (0..<size / 2).map { sin(2 * Double.pi * Double($0) / Double(size)) }
        reversed = (0..<size).map { index in
            var result = 0
            for bit in 0..<bits where index & (1 << bit) != 0 {
                result |= 1 << (bits - 1 - bit)
            }
            return result
        }
    }

    func transform(_ re: UnsafeMutablePointer<Double>, _ im: UnsafeMutablePointer<Double>, inverse: Bool) {
        for index in 0..<size {
            let other = reversed[index]
            if other > index {
                swap(&re[index], &re[other])
                swap(&im[index], &im[other])
            }
        }
        let sign = inverse ? 1.0 : -1.0
        cosines.withUnsafeBufferPointer { cosines in
            sines.withUnsafeBufferPointer { sines in
                var length = 2
                while length <= size {
                    let half = length / 2
                    let step = size / length
                    var start = 0
                    while start < size {
                        var k = 0
                        while k < half {
                            let wr = cosines[k * step]
                            let wi = sign * sines[k * step]
                            let a = start + k
                            let b = a + half
                            let vr = re[b] * wr - im[b] * wi
                            let vi = re[b] * wi + im[b] * wr
                            re[b] = re[a] - vr
                            im[b] = im[a] - vi
                            re[a] += vr
                            im[a] += vi
                            k += 1
                        }
                        start += length
                    }
                    length *= 2
                }
            }
        }
    }
}

import Foundation

/// Turns NetworkTables values into field poses. Understands WPILib structs
/// (Pose2d, Pose3d, Transform2d, Translation2d/3d and arrays of them) and legacy double arrays.
public enum PoseCodec {
    public static let poseTypes: Set<String> = [
        "struct:Pose2d", "struct:Pose2d[]", "struct:Pose3d", "struct:Pose3d[]",
        "struct:Transform2d", "struct:Transform2d[]",
        "struct:Translation2d", "struct:Translation2d[]",
        "struct:Translation3d", "struct:Translation3d[]",
        "double[]",
    ]

    public static func isPoseType(_ type: String) -> Bool { poseTypes.contains(type) }

    /// - Parameter doubleArrayDegrees: legacy `double[]` rotations are in degrees (Field2d style) instead of radians.
    public static func decode(type: String, value: MsgPackValue, doubleArrayDegrees: Bool = false) -> [Pose3d]? {
        switch type {
        case "struct:Pose2d", "struct:Pose2d[]", "struct:Transform2d", "struct:Transform2d[]":
            return value.data.map { chunks($0, size: 24).map { d in
                Pose2d(x: d[0], y: d[1], theta: d[2]).pose3d } }
        case "struct:Pose3d", "struct:Pose3d[]":
            return value.data.map { chunks($0, size: 56).map { d in
                Pose3d(x: d[0], y: d[1], z: d[2], qw: d[3], qx: d[4], qy: d[5], qz: d[6]) } }
        case "struct:Translation2d", "struct:Translation2d[]":
            return value.data.map { chunks($0, size: 16).map { d in Pose3d(x: d[0], y: d[1], z: 0, yaw: 0) } }
        case "struct:Translation3d", "struct:Translation3d[]":
            return value.data.map { chunks($0, size: 24).map { d in Pose3d(x: d[0], y: d[1], z: d[2], yaw: 0) } }
        case "double[]":
            guard let arr = value.array?.compactMap(\.double) else { return nil }
            if arr.isEmpty { return [] }
            if arr.count % 3 == 0 {
                return stride(from: 0, to: arr.count, by: 3).map { i in
                    let th = doubleArrayDegrees ? Angle.radians(arr[i + 2]) : arr[i + 2]
                    return Pose2d(x: arr[i], y: arr[i + 1], theta: th).pose3d
                }
            }
            if arr.count % 7 == 0 {
                return stride(from: 0, to: arr.count, by: 7).map { i in
                    Pose3d(x: arr[i], y: arr[i + 1], z: arr[i + 2], qw: arr[i + 3], qx: arr[i + 4], qy: arr[i + 5], qz: arr[i + 6])
                }
            }
            return nil
        default:
            return nil
        }
    }

    /// Splits little-endian packed doubles into fixed-size records.
    static func chunks(_ data: Data, size: Int) -> [[Double]] {
        let count = data.count / size
        guard count > 0 else { return [] }
        let n = size / 8
        return data.withUnsafeBytes { raw -> [[Double]] in
            (0..<count).map { i in
                (0..<n).map { j in
                    Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: i * size + j * 8, as: UInt64.self)))
                }
            }
        }
    }

    public static func encodePose2d(_ p: Pose2d) -> Data {
        var d = Data(capacity: 24)
        for v in [p.x, p.y, p.theta] {
            withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) }
        }
        return d
    }
}

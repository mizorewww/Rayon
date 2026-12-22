//
//  RemoteDesktopTypes.swift
//  RayonModule
//
//  Shared types for the remote-desktop feature, protocol-agnostic: a VNC
//  session and a UU Remote session both report the same shape.
//

import CoreGraphics
import Foundation
import IOSurface

/// A picture of the remote screen: an IOSurface, held in use for as long
/// as the picture lives, so the pool it came from (a decoder's, or the VNC
/// framebuffer's) does not draw the next one into it while it is still on
/// its way to the screen or on it. A pixel buffer cannot cross threads in
/// Swift; a surface can.
public final class RemoteDesktopPicture: Sendable {
    public let surface: IOSurface

    public init(surface: IOSurface) {
        self.surface = surface
        surface.incrementUseCount()
    }

    deinit { surface.decrementUseCount() }
}

/// A failure a remote desktop session can explain to a person.
public struct RemoteDesktopFailure: Error, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Where a remote desktop session is in its lifetime. Views match on this;
/// the strings it carries are hints for people, not state.
public enum RemoteDesktopPhase: Sendable, Equatable {
    /// Nothing started yet.
    case idle
    /// Reaching the host / transport is being set up.
    case connecting(String)
    /// The transport is up; credentials are being checked.
    case authenticating
    /// Frames and input flow.
    case connected
    /// The session ended cleanly, with an optional reason.
    case closed(String?)
    /// The session ended with a failure, with a reason for the person.
    case failed(String)
}

/// A physical mouse button, independent of how a protocol encodes it.
public enum MouseButton: String, Sendable, CaseIterable {
    case left, middle, right, back, forward
}

/// One display the remote host exposes.
public struct RemoteDisplayInfo: Identifiable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var width: Int
    public var height: Int
    /// The display's native refresh, when the host reports it.
    public var fps: Int
    public var isPrimary: Bool
    /// A display the remote software made (a UU virtual screen), which can
    /// be removed again; a physical one cannot.
    public var isVirtual: Bool
    /// The video track the host streams this display on, when it says.
    public var videoTrackIndex: Int?

    public init(id: Int, name: String = "", width: Int = 0, height: Int = 0, fps: Int = 60, isPrimary: Bool = false, isVirtual: Bool = false, videoTrackIndex: Int? = nil) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.fps = fps
        self.isPrimary = isPrimary
        self.isVirtual = isVirtual
        self.videoTrackIndex = videoTrackIndex
    }
}

/// The remote cursor as the host describes it (position is normalized to
/// the framebuffer: 0...1 on each axis).
public struct RemoteCursorInfo: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Int
    public var height: Int
    public var image: CGImage?
    public var visible: Bool

    public init(x: Double = 0, y: Double = 0, width: Int = 0, height: Int = 0, image: CGImage? = nil, visible: Bool = false) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.image = image
        self.visible = visible
    }

    public static func == (lhs: RemoteCursorInfo, rhs: RemoteCursorInfo) -> Bool {
        lhs.x == rhs.x && lhs.y == rhs.y && lhs.width == rhs.width
            && lhs.height == rhs.height && lhs.visible == rhs.visible
            && lhs.image === rhs.image
    }
}

/// How the connection carrying a desktop is doing, when the backend
/// measures it.
public struct RemoteDesktopNetwork: Equatable, Sendable {
    /// The video's bit rate over the last second.
    public var bitsPerSecond: Int?
    /// Packets lost over the last second, in percent.
    public var lossPercent: Double?
    /// Through a relay server rather than peer to peer.
    public var relayed: Bool

    public init(bitsPerSecond: Int? = nil, lossPercent: Double? = nil, relayed: Bool = false) {
        self.bitsPerSecond = bitsPerSecond
        self.lossPercent = lossPercent
        self.relayed = relayed
    }
}

/// The stream a UU Remote host sends: frame rate, quality preset and true
/// colour, as the official viewer's quality menu ("画质") offers them.
public struct RemoteDesktopStreamSettings: Equatable, Sendable {
    public var fps: Int
    /// The host's preset: 2 HD, 3 Ultra HD, 4 Original, 5 Auto.
    public var quality: Int
    /// 4:4:4 chroma instead of 4:2:0.
    public var trueColor: Bool

    public static let qualityHD = 2
    public static let qualityAuto = 5
    public static let frameRates = [30, 60, 90, 144]
    /// The presets in the official menu's order, with their bit rates.
    public static let qualities: [(value: Int, title: String)] = [
        (5, String(localized: "Auto", bundle: .module)),
        (4, String(localized: "Original · 20 Mbps", bundle: .module)),
        (3, String(localized: "Ultra HD · 8 Mbps", bundle: .module)),
        (2, String(localized: "HD · 2 Mbps", bundle: .module)),
    ]

    public init(fps: Int = 60, quality: Int = 5, trueColor: Bool = false) {
        // A rate off the menu is the nearest on it; a preset the menu no
        // longer has (Fast, Custom) is HD and Auto.
        self.fps = Self.frameRates.min { abs($0 - fps) < abs($1 - fps) } ?? 60
        self.quality = switch quality {
        case 1: Self.qualityHD
        case 2 ... 5: quality
        default: Self.qualityAuto
        }
        self.trueColor = trueColor
    }

    public init(machine: RDMachine) {
        self.init(fps: machine.uuFPS, quality: machine.uuQuality, trueColor: machine.uuTrueColor)
    }
}

/// A line to show for a moment; each is new, even with the same text.
public struct RemoteDesktopNotice: Equatable, Sendable {
    public let id = UUID()
    public let text: String

    public init(_ text: String) { self.text = text }
}

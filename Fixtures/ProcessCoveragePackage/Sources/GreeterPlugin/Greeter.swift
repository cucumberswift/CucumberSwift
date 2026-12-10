//
//  Greeter.swift
//  GreeterPlugin
//
//  The code under test, which runs in the host process. `ping` checks that the host is running, and the
//  Background step sends it, so the scores leave it out of the redundancy.
//

import Foundation

/// The reply to `line` from the host's standard input, as a C string that the host frees.
@_cdecl("greeter_handle")
public func handle(_ line: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let text = String(cString: line)
    if text == "ping" {
        return strdup("pong")
    }
    return strdup(greeting(for: text))
}

func greeting(for name: String) -> String {
    if name.isEmpty {
        return "Hello, world!"
    }
    if name.hasPrefix("Prof ") {
        return "Hello, professor!"
    }
    if name.hasPrefix("Nurse ") {
        return "Hello, nurse!"
    }
    if name.hasPrefix("Dr ") {
        return "Hello, doctor!"
    }
    if name.count > 20 {
        return "Hello, friend!"
    }
    return "Hello, \(name)!"
}

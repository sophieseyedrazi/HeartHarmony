//
//  HeartHarmonyApp.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-24.
//

import SwiftUI

@main
struct HeartHarmonyApp: App {
    @StateObject private var bluetooth = HeartRateBluetoothManager()

    var body: some Scene {
        WindowGroup {
            ContentView(bluetooth: bluetooth)
        }
    }
}

import SwiftUI

/// Pages are swiped vertically or paged with the Digital Crown.
struct ContentView: View {
    var body: some View {
        TabView {
            RideView(speedMetersPerSecond: 0)
        }
        .tabViewStyle(.verticalPage)
    }
}

struct RideView: View {
    let speedMetersPerSecond: Double

    var body: some View {
        VStack(spacing: 2) {
            Text(RideFormat.speed(metersPerSecond: speedMetersPerSecond, unit: .mph))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("mph").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

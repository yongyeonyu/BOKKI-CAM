// Copyright 2025 The MediaPipe Authors.
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy at http://www.apache.org/licenses/LICENSE-2.0
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// STBAUT1011: Swift adaptation of MediaPipe's OneEuroFilter, commit
// e55df516de42abfd97d2ddf51f07e20716733bbb. See ThirdPartyNotices.txt.
// Changes: seconds-based time, value semantics, finite-input guards, explicit
// reset, reject stale samples without advancing filter state. Raw derivative.
import Foundation

/// Causal, speed-adaptive trajectory smoothing. Stores two scalars and a
/// timestamp; never buffers video frames or waits for a future motion sample.
public struct OneEuroFilter: Sendable {
    private let minimumCutoff: Double
    private let beta: Double
    private let derivativeCutoff: Double
    private var timestamp: Double?
    private var raw = 0.0
    private var filtered = 0.0
    private var derivative = 0.0

    public init(minimumCutoff: Double = 0.65, beta: Double = 4, derivativeCutoff: Double = 1) {
        precondition(minimumCutoff.isFinite && minimumCutoff > 0)
        precondition(beta.isFinite && beta >= 0)
        precondition(derivativeCutoff.isFinite && derivativeCutoff > 0)
        self.minimumCutoff = minimumCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    public mutating func reset() {
        timestamp = nil
        raw = 0; filtered = 0; derivative = 0
    }

    public mutating func filter(_ value: Double, at time: Double) -> Double {
        guard value.isFinite, time.isFinite else { return filtered }
        guard let previous = timestamp else {
            timestamp = time; raw = value; filtered = value
            return value
        }
        let dt = time - previous
        guard dt > 0, dt.isFinite else { return filtered }
        let speed = (value - raw) / dt
        guard speed.isFinite else { return filtered }
        func alpha(_ cutoff: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }
        derivative += alpha(derivativeCutoff) * (speed - derivative)
        let cutoff = minimumCutoff + beta * abs(derivative)
        filtered += alpha(cutoff) * (value - filtered)
        raw = value; timestamp = time
        return filtered
    }
}

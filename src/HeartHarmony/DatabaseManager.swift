//
//  DatabaseManager.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import Foundation
import SQLite3

/// Tells SQLite to copy the bound bytes. Required for Swift strings, whose
/// bridged C buffer only lives for the duration of the `bind` call — binding
/// them with SQLITE_STATIC (a nil destructor) leaves SQLite reading freed
/// memory at step time and storing an empty string.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DatabaseManager {
    static let shared = DatabaseManager()

    private var db: OpaquePointer?

    /// Serializes all database access. Hot-path sample writes run async on
    /// this queue (off the CoreBluetooth callback thread); reads run sync so
    /// callers keep their synchronous API while still being ordered behind any
    /// pending writes. Because every access goes through this one serial
    /// queue, the SQLite connection is never touched from two threads at once.
    private let queue = DispatchQueue(label: "com.heartharmony.database")

    private init() {
        openDatabase()
        createTables()
    }

    private func openDatabase() {
        let fileURL = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("heart_data.sqlite")

        if sqlite3_open(fileURL.path, &db) != SQLITE_OK {
            print("Failed to open database")
        } else {
            print("Database opened at: \(fileURL.path)")
        }
    }

    private func createTables() {
        let createRecordingSessions = """
        CREATE TABLE IF NOT EXISTS recording_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            started_at TEXT NOT NULL,
            ended_at TEXT,
            notes TEXT
        );
        """

        let createHeartRateSamples = """
        CREATE TABLE IF NOT EXISTS heart_rate_samples (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            bpm INTEGER NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        let createRRIntervals = """
        CREATE TABLE IF NOT EXISTS rr_intervals (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            rr_seconds REAL NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        // The three metric tables below are ~1 Hz logs of the live estimates:
        // the numbers the UI actually displayed, not caches of something
        // recomputable. Replay from `rr_intervals` is cheap (well under a
        // second per recorded hour for any family) but cannot reproduce these
        // exactly, because the estimates are sampled at BLE notification
        // boundaries that the raw tables do not preserve.
        //
        // They are kept separate rather than merged into one wide row because
        // each family has its own window, its own availability threshold, and
        // its own `algorithmVersion` — retuning one must not invalidate the
        // others. A missing row always means "no valid estimate", which is
        // what keeps every metric column NOT NULL.

        let createTimeDomainMetrics = """
        CREATE TABLE IF NOT EXISTS time_domain_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            algorithm_version INTEGER NOT NULL,
            window_seconds REAL NOT NULL,
            window_rr_count INTEGER NOT NULL,
            last_rr_interval_id INTEGER,
            mean_rr REAL NOT NULL,
            median_rr REAL NOT NULL,
            mean_hr REAL NOT NULL,
            min_hr REAL NOT NULL,
            max_hr REAL NOT NULL,
            sdnn REAL NOT NULL,
            sdsd REAL NOT NULL,
            rmssd REAL NOT NULL,
            nn50 INTEGER NOT NULL,
            pnn50 REAL NOT NULL,
            nn20 INTEGER NOT NULL,
            pnn20 REAL NOT NULL,
            cvnn REAL NOT NULL,
            cvsd REAL NOT NULL,
            hrv_triangular_index REAL NOT NULL,
            tinn REAL NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        let createNonlinearMetrics = """
        CREATE TABLE IF NOT EXISTS nonlinear_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            algorithm_version INTEGER NOT NULL,
            window_seconds REAL NOT NULL,
            window_rr_count INTEGER NOT NULL,
            last_rr_interval_id INTEGER,
            sd1 REAL NOT NULL,
            sd2 REAL NOT NULL,
            sd1_sd2_ratio REAL NOT NULL,
            ellipse_area REAL NOT NULL,
            sample_entropy REAL NOT NULL,
            dfa_alpha1 REAL NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        // A ~1 Hz log of the live rolling-window spectral estimate — the
        // numbers the UI actually displayed, not a cache of something
        // recomputable. The exact windows depend on BLE notification
        // boundaries, which the raw tables do not preserve, so a replay from
        // `rr_intervals` alone would land close but not identical.
        //
        // `algorithm_version` is mandatory: see HRVFrequencyCalculator.
        // `last_rr_interval_id` is NULL only for the rare notification that
        // carries no RR intervals.
        let createFrequencyMetrics = """
        CREATE TABLE IF NOT EXISTS frequency_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            algorithm_version INTEGER NOT NULL,
            window_seconds REAL NOT NULL,
            window_rr_count INTEGER NOT NULL,
            last_rr_interval_id INTEGER,
            lf_power REAL NOT NULL,
            hf_power REAL NOT NULL,
            total_power REAL NOT NULL,
            lfhf_ratio REAL NOT NULL,
            lf_normalized REAL NOT NULL,
            hf_normalized REAL NOT NULL,
            lf_peak REAL NOT NULL,
            hf_peak REAL NOT NULL,
            hhi REAL NOT NULL,
            hhi_peak_frequency REAL NOT NULL,
            hhi_peak_power REAL NOT NULL,
            hhi_total_power REAL NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        let createHRIndex = """
        CREATE INDEX IF NOT EXISTS idx_hr_timestamp
        ON heart_rate_samples(timestamp);
        """

        let createRRIndex = """
        CREATE INDEX IF NOT EXISTS idx_rr_timestamp
        ON rr_intervals(timestamp);
        """

        let createTimeDomainMetricsIndex = """
        CREATE INDEX IF NOT EXISTS idx_time_domain_session
        ON time_domain_metrics(session_id, id);
        """

        let createNonlinearMetricsIndex = """
        CREATE INDEX IF NOT EXISTS idx_nonlinear_session
        ON nonlinear_metrics(session_id, id);
        """

        let createFrequencyMetricsIndex = """
        CREATE INDEX IF NOT EXISTS idx_freq_session
        ON frequency_metrics(session_id, id);
        """

        let createUserEvents = """
        CREATE TABLE IF NOT EXISTS user_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER,
            timestamp TEXT NOT NULL,
            event_type TEXT NOT NULL,
            label TEXT NOT NULL,
            FOREIGN KEY(session_id) REFERENCES recording_sessions(id)
        );
        """

        execute(createRecordingSessions)
        execute(createHeartRateSamples)
        execute(createRRIntervals)
        execute(createTimeDomainMetrics)
        execute(createNonlinearMetrics)
        execute(createFrequencyMetrics)

        execute(createHRIndex)
        execute(createRRIndex)
        execute(createTimeDomainMetricsIndex)
        execute(createNonlinearMetricsIndex)
        execute(createFrequencyMetricsIndex)
        execute(createUserEvents)
    }

    private func execute(_ sql: String) {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            print("SQL error: \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    // MARK: - Session lifecycle

    func startRecordingSession() -> Int64? {
        queue.sync {
            let sql = """
            INSERT INTO recording_sessions (started_at)
            VALUES (?);
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                return nil
            }

            sqlite3_bind_text(statement, 1, Date().iso8601String, -1, SQLITE_TRANSIENT)

            if sqlite3_step(statement) == SQLITE_DONE {
                let sessionId = sqlite3_last_insert_rowid(db)
                print("Started session id: \(sessionId)")
                sqlite3_finalize(statement)
                return sessionId
            }

            sqlite3_finalize(statement)
            return nil
        }
    }

    func endRecordingSession(sessionId: Int64) {
        queue.async { [weak self] in
            guard let self else { return }

            let sql = """
            UPDATE recording_sessions
            SET ended_at = ?
            WHERE id = ?;
            """

            var statement: OpaquePointer?
            sqlite3_prepare_v2(self.db, sql, -1, &statement, nil)

            sqlite3_bind_text(statement, 1, Date().iso8601String, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(statement, 2, sessionId)

            sqlite3_step(statement)
            sqlite3_finalize(statement)
        }
    }

    /// Stamps `ended_at` on every session a previous run left open, using the
    /// time of its last recorded sample (or its start time if it has none).
    func closeOrphanedSessions() {
        queue.async { [weak self] in
            self?.execute("""
            UPDATE recording_sessions
            SET ended_at = COALESCE(
                (
                    SELECT MAX(timestamp)
                    FROM heart_rate_samples
                    WHERE session_id = recording_sessions.id
                ),
                started_at
            )
            WHERE ended_at IS NULL;
            """)
        }
    }

    // MARK: - Sample writes

    /// Persists one heart rate reading, its RR intervals, and whichever live
    /// HRV estimates were available, in a single transaction, asynchronously
    /// off the caller's thread.
    ///
    /// Each family in `metrics` is nil until its calculator has enough data.
    /// Nothing is logged in that case: an absent row means "no valid
    /// estimate", which keeps every metric column non-null and honest.
    func recordSample(
        sessionId: Int64,
        bpm: Int,
        rrIntervals: [Double],
        metrics: LiveMetricsSnapshot
    ) {
        queue.async { [weak self] in
            guard let self else { return }

            self.execute("BEGIN TRANSACTION;")
            self.insertHeartRateSample(sessionId: sessionId, bpm: bpm)

            for rr in rrIntervals {
                self.insertRRInterval(sessionId: sessionId, rrSeconds: rr)
            }

            // The windows these metrics were computed over all end at the last
            // RR interval just inserted, so `last_insert_rowid` names it
            // exactly — but only if this notification actually carried
            // intervals. Otherwise the most recent insert was the heart rate
            // row above, whose id would be meaningless here.
            let lastRRId = rrIntervals.isEmpty
                ? nil
                : sqlite3_last_insert_rowid(self.db)

            if let timeDomain = metrics.timeDomain {
                self.insertTimeDomainMetrics(
                    sessionId: sessionId,
                    record: timeDomain,
                    lastRRIntervalId: lastRRId
                )
            }

            if let nonlinear = metrics.nonlinear {
                self.insertNonlinearMetrics(
                    sessionId: sessionId,
                    record: nonlinear,
                    lastRRIntervalId: lastRRId
                )
            }

            if let frequency = metrics.frequency {
                self.insertFrequencyMetrics(
                    sessionId: sessionId,
                    record: frequency,
                    lastRRIntervalId: lastRRId
                )
            }

            self.execute("COMMIT;")
        }
    }

    /// Inserts a single heart rate row. Must be called on `queue`, within a
    /// surrounding transaction.
    private func insertHeartRateSample(sessionId: Int64, bpm: Int) {
        let sql = """
        INSERT INTO heart_rate_samples (session_id, timestamp, bpm)
        VALUES (?, ?, ?);
        """

        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        sqlite3_bind_int64(statement, 1, sessionId)
        sqlite3_bind_text(statement, 2, Date().iso8601String, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(statement, 3, Int32(bpm))

        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    /// Inserts a single RR interval row. Must be called on `queue`, within a
    /// surrounding transaction.
    private func insertRRInterval(sessionId: Int64, rrSeconds: Double) {
        let sql = """
        INSERT INTO rr_intervals (session_id, timestamp, rr_seconds)
        VALUES (?, ?, ?);
        """

        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        sqlite3_bind_int64(statement, 1, sessionId)
        sqlite3_bind_text(statement, 2, Date().iso8601String, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(statement, 3, rrSeconds)

        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    /// Binds the six leading columns every metric table shares and returns the
    /// next free bind index, so each family only numbers its own metric
    /// columns. Must be called on `queue`.
    private func bindMetricPrefix<Metrics>(
        _ statement: OpaquePointer?,
        sessionId: Int64,
        record: MetricRecord<Metrics>,
        algorithmVersion: Int,
        lastRRIntervalId: Int64?
    ) -> Int32 {
        sqlite3_bind_int64(statement, 1, sessionId)
        sqlite3_bind_text(statement, 2, Date().iso8601String, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(statement, 3, Int32(algorithmVersion))
        sqlite3_bind_double(statement, 4, record.windowSeconds)
        sqlite3_bind_int(statement, 5, Int32(record.windowRRCount))

        if let lastRRIntervalId {
            sqlite3_bind_int64(statement, 6, lastRRIntervalId)
        } else {
            sqlite3_bind_null(statement, 6)
        }

        return 7
    }

    /// Inserts a single time-domain metrics row. Must be called on `queue`,
    /// within a surrounding transaction.
    private func insertTimeDomainMetrics(
        sessionId: Int64,
        record: TimeDomainMetricRecord,
        lastRRIntervalId: Int64?
    ) {
        let sql = """
        INSERT INTO time_domain_metrics (
            session_id, timestamp, algorithm_version,
            window_seconds, window_rr_count, last_rr_interval_id,
            mean_rr, median_rr, mean_hr, min_hr, max_hr,
            sdnn, sdsd, rmssd,
            nn50, pnn50, nn20, pnn20,
            cvnn, cvsd, hrv_triangular_index, tinn
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        let next = bindMetricPrefix(
            statement,
            sessionId: sessionId,
            record: record,
            algorithmVersion: HRVCalculator.algorithmVersion,
            lastRRIntervalId: lastRRIntervalId
        )
        let m = record.metrics

        sqlite3_bind_double(statement, next, m.meanRR)
        sqlite3_bind_double(statement, next + 1, m.medianRR)
        sqlite3_bind_double(statement, next + 2, m.meanHR)
        sqlite3_bind_double(statement, next + 3, m.minHR)
        sqlite3_bind_double(statement, next + 4, m.maxHR)
        sqlite3_bind_double(statement, next + 5, m.sdnn)
        sqlite3_bind_double(statement, next + 6, m.sdsd)
        sqlite3_bind_double(statement, next + 7, m.rmssd)
        sqlite3_bind_int(statement, next + 8, Int32(m.nn50))
        sqlite3_bind_double(statement, next + 9, m.pnn50)
        sqlite3_bind_int(statement, next + 10, Int32(m.nn20))
        sqlite3_bind_double(statement, next + 11, m.pnn20)
        sqlite3_bind_double(statement, next + 12, m.cvnn)
        sqlite3_bind_double(statement, next + 13, m.cvsd)
        sqlite3_bind_double(statement, next + 14, m.hrvTriangularIndex)
        sqlite3_bind_double(statement, next + 15, m.tinn)

        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    /// Inserts a single nonlinear metrics row. Must be called on `queue`,
    /// within a surrounding transaction.
    private func insertNonlinearMetrics(
        sessionId: Int64,
        record: NonlinearMetricRecord,
        lastRRIntervalId: Int64?
    ) {
        let sql = """
        INSERT INTO nonlinear_metrics (
            session_id, timestamp, algorithm_version,
            window_seconds, window_rr_count, last_rr_interval_id,
            sd1, sd2, sd1_sd2_ratio, ellipse_area,
            sample_entropy, dfa_alpha1
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        let next = bindMetricPrefix(
            statement,
            sessionId: sessionId,
            record: record,
            algorithmVersion: HRVNonlinearCalculator.algorithmVersion,
            lastRRIntervalId: lastRRIntervalId
        )
        let m = record.metrics

        sqlite3_bind_double(statement, next, m.sd1)
        sqlite3_bind_double(statement, next + 1, m.sd2)
        sqlite3_bind_double(statement, next + 2, m.sd1sd2Ratio)
        sqlite3_bind_double(statement, next + 3, m.ellipseArea)
        sqlite3_bind_double(statement, next + 4, m.sampleEntropy)
        sqlite3_bind_double(statement, next + 5, m.dfaAlpha1)

        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    /// Inserts a single frequency-metrics row. Must be called on `queue`,
    /// within a surrounding transaction.
    private func insertFrequencyMetrics(
        sessionId: Int64,
        record: FrequencyMetricRecord,
        lastRRIntervalId: Int64?
    ) {
        let sql = """
        INSERT INTO frequency_metrics (
            session_id, timestamp, algorithm_version,
            window_seconds, window_rr_count, last_rr_interval_id,
            lf_power, hf_power, total_power, lfhf_ratio,
            lf_normalized, hf_normalized, lf_peak, hf_peak,
            hhi, hhi_peak_frequency, hhi_peak_power, hhi_total_power
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        let next = bindMetricPrefix(
            statement,
            sessionId: sessionId,
            record: record,
            algorithmVersion: HRVFrequencyCalculator.algorithmVersion,
            lastRRIntervalId: lastRRIntervalId
        )
        let m = record.metrics

        sqlite3_bind_double(statement, next, m.lfPower)
        sqlite3_bind_double(statement, next + 1, m.hfPower)
        sqlite3_bind_double(statement, next + 2, m.totalPower)
        sqlite3_bind_double(statement, next + 3, m.lfhfRatio)
        sqlite3_bind_double(statement, next + 4, m.lfNormalized)
        sqlite3_bind_double(statement, next + 5, m.hfNormalized)
        sqlite3_bind_double(statement, next + 6, m.lfPeak)
        sqlite3_bind_double(statement, next + 7, m.hfPeak)
        sqlite3_bind_double(statement, next + 8, m.hhi)
        sqlite3_bind_double(statement, next + 9, m.hhiPeakFrequency)
        sqlite3_bind_double(statement, next + 10, m.hhiPeakPower)
        sqlite3_bind_double(statement, next + 11, m.hhiTotalPower)

        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    func insertUserEvent(sessionId: Int64?, eventType: String, label: String) {
        queue.async { [weak self] in
            guard let self else { return }

            let sql = """
            INSERT INTO user_events (session_id, timestamp, event_type, label)
            VALUES (?, ?, ?, ?);
            """

            var statement: OpaquePointer?
            sqlite3_prepare_v2(self.db, sql, -1, &statement, nil)

            if let sessionId = sessionId {
                sqlite3_bind_int64(statement, 1, sessionId)
            } else {
                sqlite3_bind_null(statement, 1)
            }

            sqlite3_bind_text(statement, 2, Date().iso8601String, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(statement, 3, eventType, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(statement, 4, label, -1, SQLITE_TRANSIENT)

            sqlite3_step(statement)
            sqlite3_finalize(statement)

            print("Saved event: \(label)")
        }
    }

    // MARK: - Reads

    func fetchRecordingSessions() -> [RecordingSession] {
        queue.sync {
            let sql = """
            SELECT
                rs.id,
                rs.started_at,
                rs.ended_at,
                COUNT(hrs.id) AS sample_count,
                AVG(hrs.bpm) AS avg_bpm
            FROM recording_sessions rs
            LEFT JOIN heart_rate_samples hrs
                ON rs.id = hrs.session_id
            GROUP BY rs.id
            ORDER BY rs.started_at DESC;
            """

            var statement: OpaquePointer?
            var sessions: [RecordingSession] = []

            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                print("Failed to prepare fetch sessions")
                return []
            }

            while sqlite3_step(statement) == SQLITE_ROW {
                let id = sqlite3_column_int64(statement, 0)

                let startedAt = date(from: String(cString: sqlite3_column_text(statement, 1)))

                let endedAt: Date?
                if let endedText = sqlite3_column_text(statement, 2) {
                    endedAt = date(from: String(cString: endedText))
                } else {
                    endedAt = nil
                }

                let sampleCount = Int(sqlite3_column_int(statement, 3))

                let avgBPM: Double?
                if sqlite3_column_type(statement, 4) != SQLITE_NULL {
                    avgBPM = sqlite3_column_double(statement, 4)
                } else {
                    avgBPM = nil
                }

                sessions.append(
                    RecordingSession(
                        id: id,
                        startedAt: startedAt,
                        endedAt: endedAt,
                        sampleCount: sampleCount,
                        avgBPM: avgBPM
                    )
                )
            }

            sqlite3_finalize(statement)
            return sessions
        }
    }

    func fetchHeartRateSamples(sessionId: Int64) -> [HeartRateSample] {
        queue.sync {
            let sql = """
            SELECT id, timestamp, bpm
            FROM heart_rate_samples
            WHERE session_id = ?
            ORDER BY timestamp ASC, id ASC;
            """

            var statement: OpaquePointer?
            var samples: [HeartRateSample] = []

            sqlite3_prepare_v2(db, sql, -1, &statement, nil)
            sqlite3_bind_int64(statement, 1, sessionId)

            while sqlite3_step(statement) == SQLITE_ROW {
                samples.append(
                    HeartRateSample(
                        id: sqlite3_column_int64(statement, 0),
                        timestamp: date(from: String(cString: sqlite3_column_text(statement, 1))),
                        bpm: Int(sqlite3_column_int(statement, 2))
                    )
                )
            }

            sqlite3_finalize(statement)
            return samples
        }
    }

    func fetchRRIntervals(sessionId: Int64) -> [RRIntervalSample] {
        queue.sync {
            let sql = """
            SELECT id, timestamp, rr_seconds
            FROM rr_intervals
            WHERE session_id = ?
            ORDER BY timestamp ASC, id ASC;
            """

            var statement: OpaquePointer?
            var samples: [RRIntervalSample] = []

            sqlite3_prepare_v2(db, sql, -1, &statement, nil)
            sqlite3_bind_int64(statement, 1, sessionId)

            while sqlite3_step(statement) == SQLITE_ROW {
                samples.append(
                    RRIntervalSample(
                        id: sqlite3_column_int64(statement, 0),
                        timestamp: date(from: String(cString: sqlite3_column_text(statement, 1))),
                        rrSeconds: sqlite3_column_double(statement, 2)
                    )
                )
            }

            sqlite3_finalize(statement)
            return samples
        }
    }

    /// Runs a metrics query whose SELECT starts with the six shared columns,
    /// decoding those and delegating the family-specific columns — which begin
    /// at index 6 — to `decodeMetrics`. Must be called on `queue`.
    private func fetchMetrics<Metrics>(
        sql: String,
        sessionId: Int64,
        decodeMetrics: (OpaquePointer?) -> Metrics
    ) -> [MetricSample<Metrics>] {
        var statement: OpaquePointer?
        var samples: [MetricSample<Metrics>] = []

        sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        sqlite3_bind_int64(statement, 1, sessionId)

        while sqlite3_step(statement) == SQLITE_ROW {
            let lastRRIntervalId: Int64?
            if sqlite3_column_type(statement, 5) != SQLITE_NULL {
                lastRRIntervalId = sqlite3_column_int64(statement, 5)
            } else {
                lastRRIntervalId = nil
            }

            samples.append(
                MetricSample(
                    id: sqlite3_column_int64(statement, 0),
                    timestamp: date(from: String(cString: sqlite3_column_text(statement, 1))),
                    algorithmVersion: Int(sqlite3_column_int(statement, 2)),
                    windowSeconds: sqlite3_column_double(statement, 3),
                    windowRRCount: Int(sqlite3_column_int(statement, 4)),
                    lastRRIntervalId: lastRRIntervalId,
                    metrics: decodeMetrics(statement)
                )
            )
        }

        sqlite3_finalize(statement)
        return samples
    }

    /// Time-domain estimates logged during the session, oldest first.
    /// Empty for sessions recorded before this logging existed.
    func fetchTimeDomainMetrics(sessionId: Int64) -> [TimeDomainMetricSample] {
        queue.sync {
            let sql = """
            SELECT
                id, timestamp, algorithm_version,
                window_seconds, window_rr_count, last_rr_interval_id,
                mean_rr, median_rr, mean_hr, min_hr, max_hr,
                sdnn, sdsd, rmssd,
                nn50, pnn50, nn20, pnn20,
                cvnn, cvsd, hrv_triangular_index, tinn
            FROM time_domain_metrics
            WHERE session_id = ?
            ORDER BY id ASC;
            """

            return fetchMetrics(sql: sql, sessionId: sessionId) { statement in
                HRVMetrics(
                    meanRR: sqlite3_column_double(statement, 6),
                    medianRR: sqlite3_column_double(statement, 7),
                    meanHR: sqlite3_column_double(statement, 8),
                    minHR: sqlite3_column_double(statement, 9),
                    maxHR: sqlite3_column_double(statement, 10),
                    sdnn: sqlite3_column_double(statement, 11),
                    sdsd: sqlite3_column_double(statement, 12),
                    rmssd: sqlite3_column_double(statement, 13),
                    nn50: Int(sqlite3_column_int(statement, 14)),
                    pnn50: sqlite3_column_double(statement, 15),
                    nn20: Int(sqlite3_column_int(statement, 16)),
                    pnn20: sqlite3_column_double(statement, 17),
                    cvnn: sqlite3_column_double(statement, 18),
                    cvsd: sqlite3_column_double(statement, 19),
                    hrvTriangularIndex: sqlite3_column_double(statement, 20),
                    tinn: sqlite3_column_double(statement, 21)
                )
            }
        }
    }

    /// Nonlinear estimates logged during the session, oldest first. Gaps are
    /// expected mid-session as well as at the start: SampEn and DFA can fail
    /// to converge on a window that is otherwise long enough.
    func fetchNonlinearMetrics(sessionId: Int64) -> [NonlinearMetricSample] {
        queue.sync {
            let sql = """
            SELECT
                id, timestamp, algorithm_version,
                window_seconds, window_rr_count, last_rr_interval_id,
                sd1, sd2, sd1_sd2_ratio, ellipse_area,
                sample_entropy, dfa_alpha1
            FROM nonlinear_metrics
            WHERE session_id = ?
            ORDER BY id ASC;
            """

            return fetchMetrics(sql: sql, sessionId: sessionId) { statement in
                HRVNonlinearMetrics(
                    sd1: sqlite3_column_double(statement, 6),
                    sd2: sqlite3_column_double(statement, 7),
                    sd1sd2Ratio: sqlite3_column_double(statement, 8),
                    ellipseArea: sqlite3_column_double(statement, 9),
                    sampleEntropy: sqlite3_column_double(statement, 10),
                    dfaAlpha1: sqlite3_column_double(statement, 11)
                )
            }
        }
    }

    /// Frequency-domain estimates logged during the session, oldest first.
    /// Empty for sessions recorded before this logging existed.
    func fetchFrequencyMetrics(sessionId: Int64) -> [FrequencyMetricSample] {
        queue.sync {
            let sql = """
            SELECT
                id, timestamp, algorithm_version,
                window_seconds, window_rr_count, last_rr_interval_id,
                lf_power, hf_power, total_power, lfhf_ratio,
                lf_normalized, hf_normalized, lf_peak, hf_peak,
                hhi, hhi_peak_frequency, hhi_peak_power, hhi_total_power
            FROM frequency_metrics
            WHERE session_id = ?
            ORDER BY id ASC;
            """

            return fetchMetrics(sql: sql, sessionId: sessionId) { statement in
                HRVFrequencyMetrics(
                    lfPower: sqlite3_column_double(statement, 6),
                    hfPower: sqlite3_column_double(statement, 7),
                    totalPower: sqlite3_column_double(statement, 8),
                    lfhfRatio: sqlite3_column_double(statement, 9),
                    lfNormalized: sqlite3_column_double(statement, 10),
                    hfNormalized: sqlite3_column_double(statement, 11),
                    lfPeak: sqlite3_column_double(statement, 12),
                    hfPeak: sqlite3_column_double(statement, 13),
                    hhi: sqlite3_column_double(statement, 14),
                    hhiPeakFrequency: sqlite3_column_double(statement, 15),
                    hhiPeakPower: sqlite3_column_double(statement, 16),
                    hhiTotalPower: sqlite3_column_double(statement, 17)
                )
            }
        }
    }

    /// The most recently recorded event of any of `eventTypes`, or nil if none
    /// was ever recorded.
    ///
    /// Deliberately not scoped to a session. An activity can outlive the
    /// session it started in — the strap drops, `endRecordingSession` closes
    /// one, reconnecting opens another — so the caller needs the last event
    /// regardless of which session logged it, or of whether it was logged with
    /// no session at all.
    func fetchLatestUserEvent(ofTypes eventTypes: [String]) -> UserEvent? {
        guard !eventTypes.isEmpty else { return nil }

        return queue.sync {
            let placeholders = eventTypes
                .map { _ in "?" }
                .joined(separator: ", ")

            let sql = """
            SELECT id, timestamp, event_type, label
            FROM user_events
            WHERE event_type IN (\(placeholders))
            ORDER BY timestamp DESC, id DESC
            LIMIT 1;
            """

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                print("Failed to prepare fetch latest user event")
                return nil
            }

            for (offset, eventType) in eventTypes.enumerated() {
                sqlite3_bind_text(
                    statement,
                    Int32(offset + 1),
                    eventType,
                    -1,
                    SQLITE_TRANSIENT
                )
            }

            var event: UserEvent?

            if sqlite3_step(statement) == SQLITE_ROW {
                event = UserEvent(
                    id: sqlite3_column_int64(statement, 0),
                    timestamp: date(from: String(cString: sqlite3_column_text(statement, 1))),
                    eventType: String(cString: sqlite3_column_text(statement, 2)),
                    label: String(cString: sqlite3_column_text(statement, 3))
                )
            }

            sqlite3_finalize(statement)
            return event
        }
    }

    func fetchUserEvents(sessionId: Int64) -> [UserEvent] {
        queue.sync {
            let sql = """
            SELECT id, timestamp, event_type, label
            FROM user_events
            WHERE session_id = ?
            ORDER BY timestamp ASC, id ASC;
            """

            var statement: OpaquePointer?
            var events: [UserEvent] = []

            sqlite3_prepare_v2(db, sql, -1, &statement, nil)
            sqlite3_bind_int64(statement, 1, sessionId)

            while sqlite3_step(statement) == SQLITE_ROW {
                events.append(
                    UserEvent(
                        id: sqlite3_column_int64(statement, 0),
                        timestamp: date(from: String(cString: sqlite3_column_text(statement, 1))),
                        eventType: String(cString: sqlite3_column_text(statement, 2)),
                        label: String(cString: sqlite3_column_text(statement, 3))
                    )
                )
            }

            sqlite3_finalize(statement)
            return events
        }
    }
}

/// Shared ISO8601 formatter for the TEXT timestamp columns. Only ever touched
/// from `DatabaseManager.queue`, so a single instance is safe to reuse.
///
/// Fractional seconds are essential, not cosmetic: a notification carries
/// several RR intervals and they are all written within the same second, so at
/// whole-second resolution their stored order is ambiguous and gaps shorter
/// than a second are invisible.
private let iso8601Formatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

/// Parses the whole-second timestamps written before fractional seconds were
/// added. `ISO8601DateFormatter` does not accept both shapes with one option
/// set, so rows from older sessions need this second pass.
private let legacyISO8601Formatter = ISO8601DateFormatter()

private extension DatabaseManager {
    /// Parses a stored ISO8601 timestamp, accepting both the current
    /// fractional-second format and the whole-second format used by earlier
    /// versions. Falls back to the Unix epoch for unparseable text (all
    /// timestamps are written by `iso8601String`, so this is defensive only).
    func date(from text: String) -> Date {
        iso8601Formatter.date(from: text)
            ?? legacyISO8601Formatter.date(from: text)
            ?? Date(timeIntervalSince1970: 0)
    }
}

private extension Date {
    var iso8601String: String {
        iso8601Formatter.string(from: self)
    }
}

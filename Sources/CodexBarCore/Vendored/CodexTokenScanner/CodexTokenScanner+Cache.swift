import Foundation
#if canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

extension CodexTokenScanner {
    // MARK: - Cached rows

    static func makeFileUsage(
        metadata: CodexFileMetadata,
        days: [String: [String: [Int]]],
        parsed: CodexParseResult,
        sessionId: String?,
        forkBaselineDependencyKey: String?,
        rows: [CodexUsageRow]?) -> CodexTokenFileUsage
    {
        CodexTokenFileUsage(
            mtimeUnixMs: metadata.mtimeUnixMs,
            size: metadata.size,
            days: days,
            parsedBytes: parsed.parsedBytes,
            lastModel: parsed.lastModel,
            lastTotals: parsed.lastTotals,
            lastCountedTotals: parsed.lastCountedTotals,
            lastRawTotalsBaseline: parsed.lastRawTotalsBaseline,
            lastRawTotalsWatermark: parsed.lastRawTotalsWatermark,
            seenRawTotals: parsed.seenRawTotals,
            hasDivergentTotals: parsed.hasDivergentTotals,
            hasInterleavedTotals: parsed.hasInterleavedTotals,
            lastCodexTurnID: parsed.lastCodexTurnID,
            sessionId: sessionId,
            forkedFromId: parsed.forkedFromId,
            forkBaselineDependencyKey: forkBaselineDependencyKey,
            codexRows: rows)
    }

    static func makeFileUsage(
        metadata: CodexFileMetadata,
        days: [String: [String: [Int]]],
        preserving usage: CodexTokenFileUsage,
        rows: [CodexUsageRow]?) -> CodexTokenFileUsage
    {
        CodexTokenFileUsage(
            mtimeUnixMs: metadata.mtimeUnixMs,
            size: metadata.size,
            days: days,
            parsedBytes: usage.parsedBytes,
            lastModel: usage.lastModel,
            lastTotals: usage.lastTotals,
            lastCountedTotals: usage.lastCountedTotals,
            lastRawTotalsBaseline: usage.lastRawTotalsBaseline,
            lastRawTotalsWatermark: usage.lastRawTotalsWatermark,
            seenRawTotals: usage.seenRawTotals,
            hasDivergentTotals: usage.hasDivergentTotals,
            hasInterleavedTotals: usage.hasInterleavedTotals,
            lastCodexTurnID: usage.lastCodexTurnID,
            sessionId: usage.sessionId,
            forkedFromId: usage.forkedFromId,
            forkBaselineDependencyKey: usage.forkBaselineDependencyKey,
            codexRows: rows)
    }

    static func mergeCodexRows(
        _ existing: [CodexUsageRow]?,
        rows: [CodexUsageRow],
        sessionId: String?) -> [CodexUsageRow]?
    {
        var merged = (existing ?? []).filter { self.hasStableCodexRowIdentity($0) }
        var keys = Set(merged.map { Self.codexUsageRowKey(sessionId: sessionId, row: $0) })
        for row in rows {
            let key = Self.codexUsageRowKey(sessionId: sessionId, row: row)
            guard keys.insert(key).inserted else { continue }
            merged.append(row)
        }
        return merged.isEmpty ? nil : merged
    }

    static func hasStableCodexRowIdentity(_ row: CodexUsageRow) -> Bool {
        row.eventIndex != nil
    }

    static func cachedCodexRowsNeedIdentityRescan(_ usage: CodexTokenFileUsage) -> Bool {
        let rows = usage.codexRows ?? []
        return (!usage.days.isEmpty && rows.isEmpty) || rows.contains { !Self.hasStableCodexRowIdentity($0) }
    }

    static func nextCodexUsageRowIndex(_ rows: [CodexUsageRow]?) -> Int {
        rows?.compactMap(\.eventIndex).max().map { $0 + 1 } ?? 0
    }

    static func codexUsageRowKey(
        sessionId: String?,
        fileIdentity: String? = nil,
        row: CodexUsageRow) -> String
    {
        [
            sessionId.map { "session:\($0)" } ?? "file:\(fileIdentity ?? "")",
            row.turnID ?? "",
            row.eventIndex.map(String.init) ?? "",
            row.day,
            row.model,
            String(row.input),
            String(row.cached),
            String(row.output),
        ].joined(separator: "\u{1F}")
    }

    static func uniqueCodexRows(
        rows: [CodexUsageRow],
        sessionId: String?,
        fileIdentity: String,
        state: inout CodexScanState) -> [CodexUsageRow]
    {
        var unique: [CodexUsageRow] = []
        var acceptedKeys = Set<String>()
        for row in rows {
            let key = Self.codexUsageRowKey(sessionId: sessionId, fileIdentity: fileIdentity, row: row)
            guard !state.seenCodexUsageRowKeys.contains(key), acceptedKeys.insert(key).inserted else { continue }
            unique.append(row)
        }
        state.seenCodexUsageRowKeys.formUnion(acceptedKeys)
        return unique
    }

    static func rememberCodexRows(
        _ rows: [CodexUsageRow],
        sessionId: String?,
        fileIdentity: String,
        state: inout CodexScanState)
    {
        for row in rows {
            state.seenCodexUsageRowKeys.insert(self.codexUsageRowKey(
                sessionId: sessionId,
                fileIdentity: fileIdentity,
                row: row))
        }
    }

    static func codexFileDays(rows: [CodexUsageRow]) -> [String: [String: [Int]]] {
        var days: [String: [String: [Int]]] = [:]
        for row in rows {
            days[row.day, default: [:]][row.model] = Self.addPacked(
                a: days[row.day]?[row.model] ?? [],
                b: [row.input, row.cached, row.output],
                sign: 1)
        }
        return days
    }

    static func codexFileUsageByFilteringRows(
        _ usage: CodexTokenFileUsage,
        rows: [CodexUsageRow],
        context: CodexFileScanContext,
        metadata: CodexFileMetadata) -> CodexTokenFileUsage
    {
        var days = Self.fileDaysOutsideScanWindow(usage.days, range: context.range)
        let rowsInWindow = rows.filter {
            CodexTokenDayRange.isInRange(
                dayKey: $0.day,
                since: context.range.scanSinceKey,
                until: context.range.scanUntilKey)
        }
        Self.mergeFileDays(existing: &days, delta: Self.codexFileDays(rows: rowsInWindow))
        return Self.makeFileUsage(metadata: metadata, days: days, preserving: usage, rows: rows)
    }

    // MARK: - File scan orchestration

    struct CodexFileMetadata {
        let path: String
        let mtimeUnixMs: Int64
        let size: Int64
        let fileId: String?
    }

    struct CodexFileScanInput {
        let fileURL: URL
        let metadata: CodexFileMetadata
        let cached: CodexTokenFileUsage?
    }

    static func codexFileMetadata(fileURL: URL) -> CodexFileMetadata {
        let path = fileURL.path
        var info = stat()
        guard path.withCString({ fstatat(AT_FDCWD, $0, &info, 0) }) == 0 else {
            return CodexFileMetadata(path: path, mtimeUnixMs: 0, size: 0, fileId: nil)
        }
        #if os(Linux)
            let modifiedSeconds = Int64(info.st_mtim.tv_sec)
            let modifiedNanoseconds = Int64(info.st_mtim.tv_nsec)
        #else
            let modifiedSeconds = Int64(info.st_mtimespec.tv_sec)
            let modifiedNanoseconds = Int64(info.st_mtimespec.tv_nsec)
        #endif
        return CodexFileMetadata(
            path: path,
            mtimeUnixMs: modifiedSeconds * 1000 + modifiedNanoseconds / 1_000_000,
            size: Int64(info.st_size),
            fileId: "\(info.st_dev):\(info.st_ino)")
    }

    static func dropCachedCodexFile(
        path: String,
        cached: CodexTokenFileUsage?,
        cache: inout CodexTokenCache)
    {
        if let cached {
            self.applyFileDays(cache: &cache, fileDays: cached.days, sign: -1)
        }
        cache.files.removeValue(forKey: path)
    }

    static func rememberScannedCodexFile(
        input: CodexFileScanInput,
        session: CodexScannedSession,
        rows: [CodexUsageRow],
        context: CodexFileScanContext,
        state: inout CodexScanState)
    {
        if let sessionId = session.id {
            context.resources.fileIndex.remember(fileURL: input.fileURL, sessionId: sessionId)
            if session.contributedUsage {
                state.contributingSessionIds.insert(sessionId)
            }
        }
        Self.rememberCodexRows(
            rows,
            sessionId: session.id,
            fileIdentity: input.metadata.path,
            state: &state)
        if let fileId = input.metadata.fileId {
            state.seenFileIds.insert(fileId)
        }
    }

    static func keepCachedCodexFileIfFresh(
        input: CodexFileScanInput,
        context: CodexFileScanContext,
        cache: inout CodexTokenCache,
        state: inout CodexScanState) throws -> Bool
    {
        guard let cached = input.cached,
              cached.mtimeUnixMs == input.metadata.mtimeUnixMs,
              cached.size == input.metadata.size,
              cached.sessionId != nil,
              !context.forceFullScan,
              !Self.cachedCodexRowsNeedIdentityRescan(cached)
        else {
            return false
        }

        if let parentSessionId = cached.forkedFromId {
            guard let cachedDependencyKey = cached.forkBaselineDependencyKey else { return false }
            if cachedDependencyKey != Self.codexForkDependencyNotRequiredKey {
                let currentDependencyKey = try context.resources.inheritedResolver
                    .currentDependencyKey(for: parentSessionId)
                guard cachedDependencyKey == currentDependencyKey else { return false }
            }
        }

        let cachedRows = cached.codexRows ?? []
        let sessionAlreadyContributed = cached.sessionId.map { state.contributingSessionIds.contains($0) } ?? false
        if sessionAlreadyContributed {
            guard !cachedRows.isEmpty else { return false }
            let uniqueRows = Self.uniqueCodexRows(
                rows: cachedRows,
                sessionId: cached.sessionId,
                fileIdentity: input.metadata.path,
                state: &state)
            guard !uniqueRows.isEmpty else {
                Self.dropCachedCodexFile(path: input.metadata.path, cached: cached, cache: &cache)
                return true
            }
            Self.applyFileDays(cache: &cache, fileDays: cached.days, sign: -1)
            let filtered = Self.codexFileUsageByFilteringRows(
                cached,
                rows: uniqueRows,
                context: context,
                metadata: input.metadata)
            cache.files[input.metadata.path] = filtered
            Self.applyFileDays(cache: &cache, fileDays: filtered.days, sign: 1)
            Self.rememberScannedCodexFile(
                input: input,
                session: CodexScannedSession(id: cached.sessionId, days: filtered.days),
                rows: uniqueRows,
                context: context,
                state: &state)
            return true
        }

        Self.rememberScannedCodexFile(
            input: input,
            session: CodexScannedSession(id: cached.sessionId, days: cached.days),
            rows: cachedRows,
            context: context,
            state: &state)
        return true
    }

    static func appendCodexFileIncrementIfPossible(
        input: CodexFileScanInput,
        context: CodexFileScanContext,
        cache: inout CodexTokenCache,
        state: inout CodexScanState) throws -> Bool
    {
        try context.checkCancellation?()
        guard let cached = input.cached,
              cached.sessionId != nil,
              !context.forceFullScan,
              !Self.cachedCodexRowsNeedIdentityRescan(cached)
        else {
            return false
        }

        // Subagent ownership depends on its complete prefix, so tail-only parsing is unsafe.
        if try Self.codexFileIsSubagentThread(
            fileURL: input.fileURL,
            checkCancellation: context.checkCancellation)
        {
            return false
        }

        let startOffset = cached.parsedBytes ?? cached.size
        let initialCountedTotals = cached.lastCountedTotals ?? cached.lastTotals
        let initialRawTotalsBaseline = cached.lastRawTotalsBaseline ?? cached.lastTotals
        let initialHasDivergentTotals = cached.hasDivergentTotals ?? (cached.lastTotals == nil)
        let hasIncompleteInterleaveState =
            (cached.hasInterleavedTotals == true && cached.lastRawTotalsWatermark == nil)
                || (cached.lastRawTotalsWatermark != nil && cached.hasInterleavedTotals == nil)
                || (initialHasDivergentTotals && cached.lastRawTotalsWatermark == nil)
        guard input.metadata.size > cached.size,
              startOffset > 0,
              startOffset <= input.metadata.size,
              initialCountedTotals != nil,
              cached.forkedFromId == nil,
              !hasIncompleteInterleaveState
        else {
            return false
        }

        let delta = try Self.parseCodexFileCancellable(
            fileURL: input.fileURL,
            range: context.range,
            startOffset: startOffset,
            initialModel: cached.lastModel,
            initialTotals: initialCountedTotals,
            initialRawTotalsBaseline: initialRawTotalsBaseline,
            initialRawTotalsWatermark: cached.lastRawTotalsWatermark,
            initialSeenRawTotals: cached.seenRawTotals ?? [],
            initialHasDivergentTotals: initialHasDivergentTotals,
            initialHasInterleavedTotals: cached.hasInterleavedTotals ?? false,
            initialCodexTurnID: cached.lastCodexTurnID,
            initialCodexUsageRowIndex: Self.nextCodexUsageRowIndex(cached.codexRows),
            checkCancellation: context.checkCancellation)
        guard delta.forkedFromId == nil else { return false }

        let sessionId = delta.sessionId ?? cached.sessionId
        let sessionAlreadyContributed = sessionId.map { state.contributingSessionIds.contains($0) } ?? false
        let cachedRows = cached.codexRows ?? []
        let retainedRows: [CodexUsageRow]
        if sessionAlreadyContributed {
            retainedRows = Self.uniqueCodexRows(
                rows: cachedRows,
                sessionId: sessionId,
                fileIdentity: input.metadata.path,
                state: &state)
        } else {
            Self.rememberCodexRows(
                cachedRows,
                sessionId: sessionId,
                fileIdentity: input.metadata.path,
                state: &state)
            retainedRows = cachedRows
        }
        let uniqueRows = Self.uniqueCodexRows(
            rows: delta.rows,
            sessionId: sessionId,
            fileIdentity: input.metadata.path,
            state: &state)

        let retainedUsage = sessionAlreadyContributed
            ? Self.codexFileUsageByFilteringRows(
                cached,
                rows: retainedRows,
                context: context,
                metadata: input.metadata)
            : cached
        if sessionAlreadyContributed, retainedUsage.days.isEmpty, uniqueRows.isEmpty {
            Self.dropCachedCodexFile(path: input.metadata.path, cached: cached, cache: &cache)
            return true
        }

        let uniqueDays = Self.codexFileDays(rows: uniqueRows)
        if sessionAlreadyContributed {
            Self.applyFileDays(cache: &cache, fileDays: cached.days, sign: -1)
            Self.applyFileDays(cache: &cache, fileDays: retainedUsage.days, sign: 1)
        }
        Self.applyFileDays(cache: &cache, fileDays: uniqueDays, sign: 1)

        var mergedDays = retainedUsage.days
        Self.mergeFileDays(existing: &mergedDays, delta: uniqueDays)
        cache.files[input.metadata.path] = Self.makeFileUsage(
            metadata: input.metadata,
            days: mergedDays,
            parsed: delta,
            sessionId: sessionId,
            forkBaselineDependencyKey: retainedUsage.forkBaselineDependencyKey,
            rows: Self.mergeCodexRows(retainedRows, rows: uniqueRows, sessionId: sessionId))
        Self.rememberScannedCodexFile(
            input: input,
            session: CodexScannedSession(id: sessionId, days: mergedDays),
            rows: uniqueRows,
            context: context,
            state: &state)
        return true
    }

    static func rescanCodexFile(
        input: CodexFileScanInput,
        context: CodexFileScanContext,
        cache: inout CodexTokenCache,
        state: inout CodexScanState) throws
    {
        try context.checkCancellation?()
        if let cached = input.cached {
            self.applyFileDays(cache: &cache, fileDays: cached.days, sign: -1)
        }

        var usageDays = Self.fileDaysOutsideScanWindow(input.cached?.days ?? [:], range: context.range)
        let parsed = try Self.parseCodexFileCancellable(
            fileURL: input.fileURL,
            range: context.range,
            inheritedTotalsResolver: context.resources.inheritedResolver.inheritedTotals(for:atOrBefore:),
            checkCancellation: context.checkCancellation)
        let forkBaselineDependencyKey = Self.codexForkBaselineDependencyKey(
            parentSessionId: parsed.forkedFromId,
            dependsOnParentTotals: parsed.dependsOnParentTotals,
            inheritedResolver: context.resources.inheritedResolver)
        let sessionId = parsed.sessionId ?? input.cached?.sessionId
        let uniqueRows = Self.uniqueCodexRows(
            rows: parsed.rows,
            sessionId: sessionId,
            fileIdentity: input.metadata.path,
            state: &state)
        if let sessionId,
           state.contributingSessionIds.contains(sessionId),
           uniqueRows.isEmpty,
           usageDays.isEmpty
        {
            cache.files.removeValue(forKey: input.metadata.path)
            return
        }

        let uniqueDays = Self.codexFileDays(rows: uniqueRows)
        Self.mergeFileDays(existing: &usageDays, delta: uniqueDays)
        let retainedRows = (input.cached?.codexRows ?? []).filter {
            !CodexTokenDayRange.isInRange(
                dayKey: $0.day,
                since: context.range.scanSinceKey,
                until: context.range.scanUntilKey)
        }
        cache.files[input.metadata.path] = Self.makeFileUsage(
            metadata: input.metadata,
            days: usageDays,
            parsed: parsed,
            sessionId: sessionId,
            forkBaselineDependencyKey: forkBaselineDependencyKey,
            rows: Self.mergeCodexRows(retainedRows, rows: uniqueRows, sessionId: sessionId))
        Self.applyFileDays(cache: &cache, fileDays: usageDays, sign: 1)
        Self.rememberScannedCodexFile(
            input: input,
            session: CodexScannedSession(id: sessionId, days: usageDays),
            rows: uniqueRows,
            context: context,
            state: &state)
    }

    static func codexForkBaselineDependencyKey(
        parentSessionId: String?,
        dependsOnParentTotals: Bool,
        inheritedResolver: CodexInheritedTotalsResolver) -> String?
    {
        guard let parentSessionId else { return nil }
        guard dependsOnParentTotals else { return Self.codexForkDependencyNotRequiredKey }
        return inheritedResolver.dependencyKeyUsed(for: parentSessionId)
    }

    // MARK: - Daily aggregation

    static func mergeFileDays(
        existing: inout [String: [String: [Int]]],
        delta: [String: [String: [Int]]])
    {
        for (day, models) in delta {
            var dayModels = existing[day] ?? [:]
            for (model, packed) in models {
                let merged = self.addPacked(a: dayModels[model] ?? [], b: packed, sign: 1)
                if merged.allSatisfy({ $0 == 0 }) {
                    dayModels.removeValue(forKey: model)
                } else {
                    dayModels[model] = merged
                }
            }
            if dayModels.isEmpty {
                existing.removeValue(forKey: day)
            } else {
                existing[day] = dayModels
            }
        }
    }

    static func fileDaysOutsideScanWindow(
        _ days: [String: [String: [Int]]],
        range: CodexTokenDayRange) -> [String: [String: [Int]]]
    {
        days.filter {
            !CodexTokenDayRange.isInRange(dayKey: $0.key, since: range.scanSinceKey, until: range.scanUntilKey)
        }
    }

    static func applyFileDays(cache: inout CodexTokenCache, fileDays: [String: [String: [Int]]], sign: Int) {
        for (day, models) in fileDays {
            var dayModels = cache.days[day] ?? [:]
            for (model, packed) in models {
                let merged = self.addPacked(a: dayModels[model] ?? [], b: packed, sign: sign)
                if merged.allSatisfy({ $0 == 0 }) {
                    dayModels.removeValue(forKey: model)
                } else {
                    dayModels[model] = merged
                }
            }
            if dayModels.isEmpty {
                cache.days.removeValue(forKey: day)
            } else {
                cache.days[day] = dayModels
            }
        }
    }

    static func pruneDays(cache: inout CodexTokenCache, sinceKey: String, untilKey: String) {
        for key in cache.days.keys where !CodexTokenDayRange.isInRange(dayKey: key, since: sinceKey, until: untilKey) {
            cache.days.removeValue(forKey: key)
        }
    }

    static func pruneForceRescanFilesOutsideWindow(
        cache: inout CodexTokenCache,
        range: CodexTokenDayRange,
        isForceRescan: Bool)
    {
        guard isForceRescan else { return }
        for key in cache.files.keys {
            guard let old = cache.files[key],
                  !old.touchesCodexScanWindow(sinceKey: range.scanSinceKey, untilKey: range.scanUntilKey)
            else {
                continue
            }
            Self.applyFileDays(cache: &cache, fileDays: old.days, sign: -1)
            cache.files.removeValue(forKey: key)
        }
    }

    static func requestedWindowExpandsCache(range: CodexTokenDayRange, cache: CodexTokenCache) -> Bool {
        guard let cachedSince = cache.scanSinceKey, let cachedUntil = cache.scanUntilKey else {
            return cache.lastScanUnixMs != 0 || !cache.files.isEmpty || !cache.days.isEmpty
        }
        return range.scanSinceKey < cachedSince || range.scanUntilKey > cachedUntil
    }

    static func requestedWindowRequiresFullRescan(range: CodexTokenDayRange, cache: CodexTokenCache) -> Bool {
        guard let cachedSince = cache.scanSinceKey else {
            return cache.lastScanUnixMs != 0 || !cache.files.isEmpty || !cache.days.isEmpty
        }
        return range.scanSinceKey < cachedSince
    }

    static func addPacked(a: [Int], b: [Int], sign: Int) -> [Int] {
        let count = max(a.count, b.count)
        return (0 ..< count).map { index in
            max(0, (a[safe: index] ?? 0) + sign * (b[safe: index] ?? 0))
        }
    }

    static func buildCodexReportFromCache(
        cache: CodexTokenCache,
        range: CodexTokenDayRange) -> CodexTokenDailyReport
    {
        let entries = cache.days.keys.sorted().compactMap { day -> CodexTokenDailyReport.Entry? in
            guard CodexTokenDayRange.isInRange(dayKey: day, since: range.sinceKey, until: range.untilKey),
                  let models = cache.days[day]
            else {
                return nil
            }
            var input = 0
            var cached = 0
            var output = 0
            for packed in models.values {
                input += packed[safe: 0] ?? 0
                cached += packed[safe: 1] ?? 0
                output += packed[safe: 2] ?? 0
            }
            return CodexTokenDailyReport.Entry(
                date: day,
                inputTokens: input,
                cachedInputTokens: cached,
                outputTokens: output)
        }
        return CodexTokenDailyReport(data: entries)
    }

    static func parseDayKey(_ key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2])
        else {
            return nil
        }
        var components = DateComponents()
        components.calendar = Calendar.current
        components.timeZone = TimeZone.current
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return components.date
    }
}

extension Data {
    func containsAscii(_ needle: String) -> Bool {
        self.range(of: Data(needle.utf8)) != nil
    }
}

extension [Int] {
    subscript(safe index: Int) -> Int? {
        self.indices.contains(index) ? self[index] : nil
    }
}

extension [UInt8] {
    subscript(safe index: Int) -> UInt8? {
        self.indices.contains(index) ? self[index] : nil
    }
}

extension CodexTokenFileUsage {
    func touchesCodexScanWindow(sinceKey: String, untilKey: String) -> Bool {
        self.days.keys.contains {
            CodexTokenScanner.CodexTokenDayRange.isInRange(dayKey: $0, since: sinceKey, until: untilKey)
        }
    }
}

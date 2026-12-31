import Foundation

/// Непрозорий receipt однієї підготовки в межах одного покоління рушія.
public struct ConversionToken: Equatable, Sendable {
    fileprivate let id: UUID
    fileprivate let generation: UInt64
}

public struct PreparedLayoutConversion: Sendable {
    public let token: ConversionToken
    public let result: TransformationResult
}

// * -- Центральний двигун перетворень --
public final class PuntoEngine: @unchecked Sendable {
    // Зберігає останній крок, щоб повторне натискання йшло тим самим циклом мов.
    private struct LayoutContext {
        let targetIdentity: String?
        let enabledLanguages: [PuntoLanguage]
        let steps: [(language: PuntoLanguage, text: String)]
        var index = 0

        var currentLanguage: PuntoLanguage { steps[index].language }
        var textAfterConversion: String { steps[index].text }

        var nextIndex: Int {
            for offset in 1..<steps.count {
                let candidate = (index + offset) % steps.count
                let step = steps[candidate]
                if (enabledLanguages.isEmpty || enabledLanguages.contains(step.language)),
                   step.text != textAfterConversion { return candidate }
            }
            return index
        }
    }

    private var layoutContext: LayoutContext?
    private struct PendingConversion {
        let token: ConversionToken
        let context: LayoutContext?
        let targetIdentity: String?
        let originalText: String
        let replacementText: String
    }

    private var unknownConversion: PendingConversion?
    private var pendingConversion: PendingConversion?
    private var generation: UInt64 = 0
    private let lock = NSLock()

    public init() {}

    // * -- Скидання контексту повторного перетворення --
    public func resetContext() {
        lock.lock()
        defer { lock.unlock() }
        invalidateContext()
    }

    /// Commit виконується лише для тієї підготовки, чию заміну підтверджено.
    @discardableResult
    public func commitPendingConversion(_ token: ConversionToken) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return commit(token)
    }

    /// Невизначені й невдалі записи скасовують старий цикл разом з очікуваним кроком.
    /// Пізнє завершення скасованої операції не може вплинути на новішу операцію.
    @discardableResult
    public func discardPendingConversion(_ token: ConversionToken) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard pendingConversion?.token == token, token.generation == generation else { return false }
        invalidateContext()
        return true
    }

    /// Доставка не доводить запис. Receipt зберігається до звірки зі свіжим читанням.
    @discardableResult
    public func recordUnknownConversion(_ token: ConversionToken) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let pending = pendingConversion,
              pending.token == token, token.generation == generation else { return false }
        invalidateContext()
        unknownConversion = pending
        return true
    }

    /// Сумісність із синхронними викликами. I/O застосунку має використовувати token.
    public func commitPendingConversion() {
        lock.lock()
        defer { lock.unlock() }
        if let token = pendingConversion?.token { _ = commit(token) }
    }

    public func discardPendingConversion() {
        lock.lock()
        defer { lock.unlock() }
        invalidateContext()
    }

    public func prepareLayoutConversion(
        _ text: String,
        settings: PuntoSettings,
        enabledLanguages: [PuntoLanguage] = PuntoLanguage.allCases,
        currentLanguage: PuntoLanguage? = nil,
        targetIdentity: String
    ) -> PreparedLayoutConversion? {
        lock.lock()
        defer { lock.unlock() }
        return prepareLayout(
            text, settings: settings, enabledLanguages: enabledLanguages,
            currentLanguage: currentLanguage, targetIdentity: targetIdentity
        )
    }

    // * -- Перемикання розкладки за фізичними клавішами --
    public func convertLayout(
        _ text: String,
        settings: PuntoSettings,
        enabledLanguages: [PuntoLanguage] = PuntoLanguage.allCases,
        currentLanguage: PuntoLanguage? = nil,
        autoCommit: Bool = true
    ) -> TransformationResult {
        lock.lock()
        defer { lock.unlock() }

        guard let prepared = prepareLayout(
            text, settings: settings, enabledLanguages: enabledLanguages,
            currentLanguage: currentLanguage, targetIdentity: nil
        ) else {
            return TransformationResult(
                command: .layout, originalText: text, replacementText: text,
                sourceLanguage: nil, targetLanguage: nil
            )
        }
        if autoCommit { _ = commit(prepared.token) }
        return prepared.result
    }

    // Виклик утримує lock під час підготовки, тому reset не вклинюється перед публікацією.
    private func prepareLayout(
        _ text: String,
        settings: PuntoSettings,
        enabledLanguages: [PuntoLanguage],
        currentLanguage: PuntoLanguage?,
        targetIdentity: String?
    ) -> PreparedLayoutConversion? {
        if let receipt = unknownConversion {
            if receipt.targetIdentity == targetIdentity {
                // Застарілий AX може повернути оригінал після paste; такий запис не повторюється.
                if text == receipt.originalText { return nil }
                if text == receipt.replacementText {
                    layoutContext = receipt.context
                }
            }
            unknownConversion = nil
        }
        if pendingConversion != nil {
            // Невизначений запис міг змінити текст, тому його старий цикл не успадковується.
            invalidateContext()
        }
        if let context = layoutContext,
           context.targetIdentity != targetIdentity || !context.textAfterConversion.utf8.elementsEqual(text.utf8) ||
           settings.switchingMode != .sequential || context.enabledLanguages != enabledLanguages {
            layoutContext = nil
        }
        generation &+= 1
        let token = ConversionToken(id: UUID(), generation: generation)
        let fallback = currentLanguage ?? (enabledLanguages.contains(.ukrainian) ? .ukrainian : .english)
        let source = layoutContext?.currentLanguage ?? LanguageDetector.detect(text, fallback: fallback)
        let target: PuntoLanguage
        let replacement: String
        let nextContext: LayoutContext?

        switch settings.switchingMode {
        case .sequential:
            // Зберігаємо варіанти від оригіналу. Зворотне перетворення пунктуації
            // та змішаних розкладок не завжди відновлює вихідний текст.
            var context = layoutContext ?? LayoutContext(
                targetIdentity: targetIdentity,
                enabledLanguages: enabledLanguages,
                steps: Self.cycle(startingWith: source, enabled: enabledLanguages).map { language in
                    (language, LayoutTransformer.transform(text, from: source, to: language))
                }
            )
            context.index = context.nextIndex
            target = context.currentLanguage
            replacement = context.textAfterConversion
            nextContext = context
        case .fixedTarget:
            target = source == .english ? settings.fixedTargetLanguage : .english
            replacement = LayoutTransformer.transform(text, from: source, to: target)
            nextContext = nil
        }
        pendingConversion = PendingConversion(
            token: token, context: nextContext, targetIdentity: targetIdentity,
            originalText: text, replacementText: replacement
        )

        let result = TransformationResult(
            command: .layout,
            originalText: text,
            replacementText: replacement,
            sourceLanguage: source,
            targetLanguage: target,
            effectiveBaseText: text
        )
        return PreparedLayoutConversion(token: token, result: result)
    }

    private func commit(_ token: ConversionToken) -> Bool {
        guard let pending = pendingConversion,
              pending.token == token, token.generation == generation else { return false }
        layoutContext = pending.context
        pendingConversion = nil
        return true
    }

    private func invalidateContext() {
        generation &+= 1
        layoutContext = nil
        pendingConversion = nil
        unknownConversion = nil
    }

    // * -- Перетворення регістру --
    public func convertCase(_ text: String, mode: CaseMode) -> TransformationResult {
        lock.lock()
        defer { lock.unlock() }
        invalidateContext()
        return TransformationResult(
            command: .letterCase,
            originalText: text,
            replacementText: CaseTransformer.transform(text, mode: mode),
            sourceLanguage: nil,
            targetLanguage: nil
        )
    }

    // * -- Транслітерація окремою командою --
    public func transliterate(_ text: String, targetLanguage: PuntoLanguage) -> TransformationResult {
        lock.lock()
        defer { lock.unlock() }
        invalidateContext()
        return Transliterator.transliterate(text, targetLanguage: targetLanguage)
    }

    // * -- Підказка для статусної іконки --
    public func nextLayoutLanguageHint(
        settings: PuntoSettings,
        enabledLanguages: [PuntoLanguage] = PuntoLanguage.allCases
    ) -> PuntoLanguage {
        lock.lock()
        defer { lock.unlock() }

        guard settings.isEnabled else {
            return layoutContext?.currentLanguage ?? settings.fixedTargetLanguage
        }

        switch settings.switchingMode {
        case .fixedTarget:
            return settings.fixedTargetLanguage
        case .sequential:
            guard let context = layoutContext,
                  context.enabledLanguages == enabledLanguages else {
                let cycle = Self.cycle(startingWith: .english, enabled: enabledLanguages)
                return cycle.count > 1 ? cycle[1] : cycle[0]
            }
            return context.steps[context.nextIndex].language
        }
    }

    // Цикл завжди починається з поточної мови, щоб наступний елемент cycle[1] був правильною наступною мовою.
    // Детермінований порядок кругової заміни: English -> Russian -> Ukrainian -> English
    private static func cycle(startingWith language: PuntoLanguage, enabled: [PuntoLanguage]) -> [PuntoLanguage] {
        let fullCycle: [PuntoLanguage] = [.english, .russian, .ukrainian]

        var filtered = fullCycle.filter { enabled.contains($0) }
        if filtered.isEmpty {
            filtered = fullCycle
        }

        if !filtered.contains(language) {
            return [language] + filtered
        }

        if let idx = filtered.firstIndex(of: language) {
            return Array(filtered[idx...] + filtered[..<idx])
        }
        return filtered
    }
}

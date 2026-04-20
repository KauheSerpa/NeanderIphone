import SwiftUI
import Combine

struct CPUFlags {
    var n: Bool = false
    var z: Bool = false
}

enum Instruction: UInt8, CaseIterable {
    case nop = 0x00
    case sta = 0x10
    case lda = 0x20
    case add = 0x30
    case orr = 0x40
    case and = 0x50
    case not = 0x60
    case jmp = 0x80
    case jn  = 0x90
    case jz  = 0xA0
    case hlt = 0xF0

    var mnemonic: String {
        switch self {
        case .nop: return "NOP"
        case .sta: return "STA"
        case .lda: return "LDA"
        case .add: return "ADD"
        case .orr: return "OR"
        case .and: return "AND"
        case .not: return "NOT"
        case .jmp: return "JMP"
        case .jn:  return "JN"
        case .jz:  return "JZ"
        case .hlt: return "HLT"
        }
    }

    var needsOperand: Bool {
        switch self {
        case .nop, .not, .hlt:
            return false
        default:
            return true
        }
    }
}

enum NumberFormat: String, CaseIterable, Identifiable {
    case hex = "Hex"
    case decimal = "Decimal"

    var id: String { rawValue }
}

enum EditableRegister: String, CaseIterable, Identifiable {
    case acc = "ACC"
    case pc = "PC"
    case ri = "RI"
    case rem = "REM"
    case rdm = "RDM"

    var id: String { rawValue }
}

enum MobileSection: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case memory = "Memória"
    case code = "Código"
    case log = "Log"

    var id: String { rawValue }
}

struct DecodedInstruction: Identifiable {
    let id = UUID()
    let address: UInt8
    let opcode: UInt8
    let instruction: Instruction?
    let operand: UInt8?
    let size: Int
    let text: String
}

struct ExecutionSnapshot: Identifiable {
    let id = UUID()
    let stepNumber: Int
    let description: String
    let pcBefore: UInt8
    let pcAfter: UInt8
    let accBefore: UInt8
    let accAfter: UInt8
}

struct Breakpoint: Hashable {
    let address: UInt8
}

final class NeanderMachine: ObservableObject {
    @Published var memory: [UInt8] = Array(repeating: 0, count: 256)
    @Published var pc: UInt8 = 0
    @Published var acc: UInt8 = 0
    @Published var ri: UInt8 = 0
    @Published var rem: UInt8 = 0
    @Published var rdm: UInt8 = 0
    @Published var flags: CPUFlags = CPUFlags()
    @Published var halted: Bool = false
    @Published var log: [String] = []
    @Published var cycleDescription: String = "Pronto"
    @Published var lastSnapshot: ExecutionSnapshot? = nil

    var breakpoints: Set<Breakpoint> = []
    private(set) var executedSteps: Int = 0
    private(set) var memoryAccesses: Int = 0

    func reset(clearMemory: Bool = false) {
        pc = 0
        acc = 0
        ri = 0
        rem = 0
        rdm = 0
        flags = CPUFlags()
        halted = false
        executedSteps = 0
        memoryAccesses = 0
        cycleDescription = "CPU reiniciada"
        lastSnapshot = nil
        log.removeAll()

        if clearMemory {
            memory = Array(repeating: 0, count: 256)
        }

        appendLog("RESET executado")
    }

    func load(bytes: [UInt8], at start: UInt8 = 0) {
        let startIndex = Int(start)
        for (offset, byte) in bytes.enumerated() where startIndex + offset < 256 {
            memory[startIndex + offset] = byte
        }
        appendLog("Programa carregado em 0x\(hex(start))")
    }

    func write(_ value: UInt8, at address: UInt8) {
        memory[Int(address)] = value
        memoryAccesses += 1
    }

    func read(_ address: UInt8) -> UInt8 {
        memoryAccesses += 1
        return memory[Int(address)]
    }

    func rawMemoryValue(_ address: UInt8) -> UInt8 {
        memory[Int(address)]
    }

    func toggleBreakpoint(_ address: UInt8) {
        let bp = Breakpoint(address: address)
        if breakpoints.contains(bp) {
            breakpoints.remove(bp)
            appendLog("Breakpoint removido em 0x\(hex(address))")
        } else {
            breakpoints.insert(bp)
            appendLog("Breakpoint adicionado em 0x\(hex(address))")
        }
    }

    func hasBreakpoint(_ address: UInt8) -> Bool {
        breakpoints.contains(Breakpoint(address: address))
    }

    @discardableResult
    func step() -> Bool {
        guard !halted else {
            appendLog("CPU já está parada (HLT).")
            cycleDescription = "CPU parada"
            return false
        }

        let pcBefore = pc
        let accBefore = acc

        rem = pc
        rdm = read(pc)
        ri = rdm
        cycleDescription = "Busca do opcode em 0x\(hex(pc))"

        guard let instruction = Instruction(rawValue: ri & 0xF0) ?? Instruction(rawValue: ri) else {
            appendLog("Instrução inválida em 0x\(hex(pc)): 0x\(hex(ri))")
            halted = true
            cycleDescription = "Instrução inválida"
            return false
        }

        let startPC = pc
        pc &+= 1

        var operand: UInt8 = 0
        if instruction.needsOperand {
            rem = pc
            operand = read(pc)
            rdm = operand
            pc &+= 1
        }

        let description = instruction.needsOperand ? "\(instruction.mnemonic) \(hex(operand))" : instruction.mnemonic

        switch instruction {
        case .nop:
            appendLog("0x\(hex(startPC)): NOP")
            cycleDescription = "NOP"
        case .sta:
            write(acc, at: operand)
            appendLog("0x\(hex(startPC)): STA 0x\(hex(operand))")
            cycleDescription = "ACC armazenado"
        case .lda:
            acc = read(operand)
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): LDA 0x\(hex(operand))")
            cycleDescription = "ACC carregado"
        case .add:
            let value = read(operand)
            acc = acc &+ value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): ADD 0x\(hex(operand))")
            cycleDescription = "Soma executada"
        case .orr:
            let value = read(operand)
            acc = acc | value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): OR 0x\(hex(operand))")
            cycleDescription = "OR executado"
        case .and:
            let value = read(operand)
            acc = acc & value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): AND 0x\(hex(operand))")
            cycleDescription = "AND executado"
        case .not:
            acc = ~acc
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): NOT")
            cycleDescription = "NOT executado"
        case .jmp:
            pc = operand
            appendLog("0x\(hex(startPC)): JMP 0x\(hex(operand))")
            cycleDescription = "Salto incondicional"
        case .jn:
            if flags.n {
                pc = operand
                appendLog("0x\(hex(startPC)): JN 0x\(hex(operand)) (desvio)")
                cycleDescription = "Salto por N"
            } else {
                appendLog("0x\(hex(startPC)): JN 0x\(hex(operand)) (sem desvio)")
                cycleDescription = "JN sem salto"
            }
        case .jz:
            if flags.z {
                pc = operand
                appendLog("0x\(hex(startPC)): JZ 0x\(hex(operand)) (desvio)")
                cycleDescription = "Salto por Z"
            } else {
                appendLog("0x\(hex(startPC)): JZ 0x\(hex(operand)) (sem desvio)")
                cycleDescription = "JZ sem salto"
            }
        case .hlt:
            halted = true
            appendLog("0x\(hex(startPC)): HLT")
            cycleDescription = "Execução encerrada"
        }

        executedSteps += 1
        lastSnapshot = ExecutionSnapshot(stepNumber: executedSteps, description: description, pcBefore: pcBefore, pcAfter: pc, accBefore: accBefore, accAfter: acc)
        return true
    }

    func decodedInstruction(at address: UInt8) -> DecodedInstruction {
        let opcode = rawMemoryValue(address)
        let instruction = Instruction(rawValue: opcode & 0xF0) ?? Instruction(rawValue: opcode)

        if let instruction {
            if instruction.needsOperand {
                let operand = rawMemoryValue(address &+ 1)
                return DecodedInstruction(address: address, opcode: opcode, instruction: instruction, operand: operand, size: 2, text: "\(instruction.mnemonic) \(hex(operand))")
            } else {
                return DecodedInstruction(address: address, opcode: opcode, instruction: instruction, operand: nil, size: 1, text: instruction.mnemonic)
            }
        }

        return DecodedInstruction(address: address, opcode: opcode, instruction: nil, operand: nil, size: 1, text: "DB \(hex(opcode))")
    }

    func setRegister(_ register: EditableRegister, value: UInt8) {
        switch register {
        case .acc:
            acc = value
            updateFlags(acc)
        case .pc:
            pc = value
        case .ri:
            ri = value
        case .rem:
            rem = value
        case .rdm:
            rdm = value
        }
        appendLog("\(register.rawValue) := 0x\(hex(value))")
    }

    func registerValue(_ register: EditableRegister) -> UInt8 {
        switch register {
        case .acc: return acc
        case .pc: return pc
        case .ri: return ri
        case .rem: return rem
        case .rdm: return rdm
        }
    }

    private func updateFlags(_ value: UInt8) {
        flags = CPUFlags(n: (value & 0b1000_0000) != 0, z: value == 0)
    }

    private func appendLog(_ text: String) {
        log.insert(text, at: 0)
        if log.count > 500 { log = Array(log.prefix(500)) }
    }

    private func hex(_ value: UInt8) -> String { String(format: "%02X", value) }
}

struct AssemblyResult {
    let bytes: [UInt8]
    let listing: [String]
}

enum AssemblyError: LocalizedError {
    case invalidInstruction(String)
    case missingOperand(String)
    case invalidOperand(String)
    case duplicateLabel(String)
    case unknownLabel(String)
    case addressOverflow

    var errorDescription: String? {
        switch self {
        case .invalidInstruction(let line): return "Instrução inválida: \(line)"
        case .missingOperand(let line): return "Operando ausente: \(line)"
        case .invalidOperand(let line): return "Operando inválido: \(line)"
        case .duplicateLabel(let label): return "Rótulo duplicado: \(label)"
        case .unknownLabel(let label): return "Rótulo não encontrado: \(label)"
        case .addressOverflow: return "Programa excede 256 bytes."
        }
    }
}

struct NeanderAssembler {
    private static let map: [String: Instruction] = [
        "NOP": .nop, "STA": .sta, "LDA": .lda, "ADD": .add, "OR": .orr,
        "AND": .and, "NOT": .not, "JMP": .jmp, "JN": .jn, "JZ": .jz, "HLT": .hlt
    ]

    static func assemble(_ source: String) throws -> AssemblyResult {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var labels: [String: UInt8] = [:]
        var parsed: [(text: String, mnemonic: String?, operand: String?, address: Int)] = []
        var address = 0

        for raw in lines {
            let cleaned = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty { continue }

            var current = cleaned
            if let range = current.range(of: ":") {
                let label = String(current[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !label.isEmpty {
                    if labels[label] != nil { throw AssemblyError.duplicateLabel(label) }
                    labels[label] = UInt8(address)
                }
                current = String(current[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if current.isEmpty { continue }
            }

            let parts = current.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let mnemonic = parts.first?.uppercased()
            let operand = parts.count > 1 ? parts.dropFirst().joined(separator: " ") : nil
            parsed.append((current, mnemonic, operand, address))

            if let mnemonic {
                guard let instruction = map[mnemonic] else { throw AssemblyError.invalidInstruction(current) }
                address += instruction.needsOperand ? 2 : 1
                if address > 256 { throw AssemblyError.addressOverflow }
            }
        }

        var bytes: [UInt8] = []
        var listing: [String] = []

        for item in parsed {
            guard let mnemonic = item.mnemonic, let instruction = map[mnemonic] else {
                throw AssemblyError.invalidInstruction(item.text)
            }
            bytes.append(instruction.rawValue)
            if instruction.needsOperand {
                guard let operandText = item.operand else { throw AssemblyError.missingOperand(item.text) }
                let operand = try resolveOperand(operandText, labels: labels)
                bytes.append(operand)
                listing.append(String(format: "%02X", item.address) + ": " + mnemonic + " " + operandText)
            } else {
                listing.append(String(format: "%02X", item.address) + ": " + mnemonic)
            }
        }

        return AssemblyResult(bytes: bytes, listing: listing)
    }

    private static func stripComment(_ line: String) -> String {
        if let index = line.firstIndex(of: ";") { return String(line[..<index]) }
        return line
    }

    private static func resolveOperand(_ text: String, labels: [String: UInt8]) throws -> UInt8 {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") {
            guard let value = UInt8(cleaned.dropFirst(2), radix: 16) else { throw AssemblyError.invalidOperand(cleaned) }
            return value
        }
        if cleaned.hasPrefix("$") {
            guard let value = UInt8(cleaned.dropFirst(), radix: 16) else { throw AssemblyError.invalidOperand(cleaned) }
            return value
        }
        if let value = UInt8(cleaned) { return value }
        if let label = labels[cleaned] { return label }
        throw AssemblyError.unknownLabel(cleaned)
    }
}

final class NeanderViewModel: ObservableObject {
    @Published var machine = NeanderMachine()
    @Published var sourceCode: String = ""
    @Published var listing: [String] = []
    @Published var assemblerMessage: String = ""
    @Published var selectedAddress: Int = 0
    @Published var selectedInstructionAddress: Int = 0
    @Published var selectedFormat: NumberFormat = .hex
    @Published var memoryEditAddress: String = "00"
    @Published var memoryEditValue: String = "00"
    @Published var breakpointAddressText: String = "00"
    @Published var registerEditValue: String = "00"
    @Published var selectedRegister: EditableRegister = .acc
    @Published var isRunning: Bool = false
    @Published var inlineEditingMemoryAddress: Int? = nil
    @Published var inlineMemoryEditText: String = ""
    @Published var inlineEditingInstructionAddress: Int? = nil
    @Published var inlineInstructionEditText: String = ""
    @Published var inlineEditingRegister: EditableRegister? = nil
    @Published var inlineRegisterEditText: String = ""

    private var runTimer: AnyCancellable?

    init() {
        loadDefaultProgram()
        syncSelectionFromAddress(0)
        syncRegisterEditor()
    }

    deinit { stopRunning() }

    func loadDefaultProgram() {
        stopRunning()
        sourceCode = """
; Soma MEM[80] + MEM[81] e guarda em FF
        LDA 0x80
        ADD 0x81
        JZ 0x0F
        STA 0xFF
        JMP 0x02
        NOP
        NOP
        NOP
        NOP
        HLT
"""
        assembleAndLoad()
        machine.write(0x0A, at: 0x80)
        machine.write(0xFF, at: 0x81)
        machine.write(0x1E, at: 0x82)
        machine.write(0x28, at: 0x83)
        machine.write(0x32, at: 0x84)
        machine.write(0x00, at: 0x85)
        selectMemoryAddress(0)
    }

    func assembleAndLoad() {
        stopRunning()
        do {
            let result = try NeanderAssembler.assemble(sourceCode)
            let oldMemory = machine.memory
            machine.reset(clearMemory: true)
            machine.load(bytes: result.bytes, at: 0)
            if result.bytes.count < 256 {
                for i in result.bytes.count..<256 { machine.memory[i] = oldMemory[i] }
            }
            listing = result.listing
            assemblerMessage = "Montagem concluída."
            selectMemoryAddress(Int(machine.pc))
            syncRegisterEditor()
        } catch {
            assemblerMessage = error.localizedDescription
            listing = []
        }
    }

    func step() {
        stopRunning()
        _ = machine.step()
        selectMemoryAddress(Int(machine.rem))
        selectedInstructionAddress = Int(machine.pc)
        syncRegisterEditor()
    }

    func toggleRunStop() { isRunning ? stopRunning() : startRunning() }

    func startRunning() {
        guard !machine.halted else {
            assemblerMessage = "CPU parada em HLT. Use Reset ou Recarregar."
            return
        }
        isRunning = true
        assemblerMessage = "Execução contínua iniciada."
        runTimer = Timer.publish(every: 0.18, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.machine.halted {
                    self.stopRunning(message: "Execução finalizada em HLT.")
                    return
                }
                if self.machine.hasBreakpoint(self.machine.pc) && self.machine.executedSteps > 0 {
                    self.stopRunning(message: "Pausado em breakpoint \(self.byteText(self.machine.pc)).")
                    return
                }
                let executed = self.machine.step()
                self.selectMemoryAddress(Int(self.machine.rem))
                self.selectedInstructionAddress = Int(self.machine.pc)
                self.syncRegisterEditor()
                if !executed { self.stopRunning(message: "Execução interrompida.") }
            }
    }

    func stopRunning(message: String? = nil) {
        runTimer?.cancel()
        runTimer = nil
        isRunning = false
        if let message { assemblerMessage = message }
    }

    func resetCPU() {
        stopRunning()
        machine.reset(clearMemory: false)
        assemblerMessage = "CPU reiniciada."
        selectMemoryAddress(Int(machine.pc))
        syncRegisterEditor()
    }

    func selectMemoryAddress(_ address: Int) {
        let safe = max(0, min(255, address))
        selectedAddress = safe
        selectedInstructionAddress = safe
        syncSelectionFromAddress(safe)
    }

    func selectInstructionAddress(_ address: Int) {
        let safe = max(0, min(255, address))
        selectedInstructionAddress = safe
        selectMemoryAddress(safe)
    }

    func beginInlineMemoryEdit(at address: Int) {
        let safe = max(0, min(255, address))
        selectMemoryAddress(safe)
        inlineEditingMemoryAddress = safe
        inlineMemoryEditText = byteText(UInt8(machine.memory[safe]))
    }

    func commitInlineMemoryEdit() {
        guard let address = inlineEditingMemoryAddress else { return }
        guard let value = parseInputByte(normalizeInput(inlineMemoryEditText)) else {
            assemblerMessage = "Valor inline inválido."
            return
        }
        machine.write(value, at: UInt8(address))
        syncSelectionFromAddress(address)
        assemblerMessage = "MEM[\(byteText(UInt8(address)))] = \(byteText(value))"
        inlineEditingMemoryAddress = nil
    }

    func beginInlineInstructionEdit(at address: Int) {
        let safe = max(0, min(255, address))
        selectInstructionAddress(safe)
        inlineEditingInstructionAddress = safe
        inlineInstructionEditText = byteText(machine.rawMemoryValue(UInt8(safe)))
    }

    func commitInlineInstructionEdit() {
        guard let address = inlineEditingInstructionAddress else { return }
        guard let value = parseInputByte(normalizeInput(inlineInstructionEditText)) else {
            assemblerMessage = "Opcode inline inválido."
            return
        }
        machine.write(value, at: UInt8(address))
        assemblerMessage = "MEM[\(byteText(UInt8(address)))] = \(byteText(value))"
        inlineEditingInstructionAddress = nil
    }

    func beginInlineRegisterEdit(_ register: EditableRegister) {
        selectRegister(register)
        inlineEditingRegister = register
        inlineRegisterEditText = byteText(machine.registerValue(register))
    }

    func commitInlineRegisterEdit() {
        guard let register = inlineEditingRegister else { return }
        guard let value = parseInputByte(normalizeInput(inlineRegisterEditText)) else {
            assemblerMessage = "Valor do registrador inline inválido."
            return
        }
        machine.setRegister(register, value: value)
        if register == .pc || register == .rem {
            selectMemoryAddress(Int(value))
        }
        syncRegisterEditor()
        assemblerMessage = "\(register.rawValue) atualizado para \(byteText(value))."
        inlineEditingRegister = nil
    }

    func writeMemoryFromEditor() {
        guard let address = parseInputByte(normalizeInput(memoryEditAddress)) else {
            assemblerMessage = "Endereço inválido."
            return
        }
        guard let value = parseInputByte(normalizeInput(memoryEditValue)) else {
            assemblerMessage = "Valor inválido."
            return
        }
        machine.write(value, at: address)
        selectedAddress = Int(address)
        syncSelectionFromAddress(Int(address))
        assemblerMessage = "MEM[\(byteText(address))] = \(byteText(value))"
    }

    func incrementSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(machine.rawMemoryValue(address) &+ 1, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Valor incrementado em \(byteText(address))."
    }

    func decrementSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(machine.rawMemoryValue(address) &- 1, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Valor decrementado em \(byteText(address))."
    }

    func clearSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(0, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Célula \(byteText(address)) zerada."
    }

    func toggleBreakpointFromEditor() {
        guard let address = parseInputByte(normalizeInput(breakpointAddressText)) else {
            assemblerMessage = "Breakpoint inválido."
            return
        }
        machine.toggleBreakpoint(address)
        breakpointAddressText = byteText(address)
        assemblerMessage = "Breakpoint atualizado em \(byteText(address))"
    }

    func toggleBreakpointAtSelection() {
        let address = UInt8(selectedAddress)
        machine.toggleBreakpoint(address)
        breakpointAddressText = byteText(address)
        assemblerMessage = "Breakpoint atualizado em \(byteText(address))"
    }

    func selectRegister(_ register: EditableRegister) {
        selectedRegister = register
        syncRegisterEditor()
    }

    func applyRegisterEdit() {
        guard let value = parseInputByte(normalizeInput(registerEditValue)) else {
            assemblerMessage = "Valor do registrador inválido."
            return
        }
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem {
            selectMemoryAddress(Int(value))
        }
        syncRegisterEditor()
        assemblerMessage = "\(selectedRegister.rawValue) atualizado para \(byteText(value))."
    }

    func incrementRegister() {
        let value = machine.registerValue(selectedRegister) &+ 1
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem { selectMemoryAddress(Int(value)) }
        syncRegisterEditor()
    }

    func decrementRegister() {
        let value = machine.registerValue(selectedRegister) &- 1
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem { selectMemoryAddress(Int(value)) }
        syncRegisterEditor()
    }

    func formatByte(_ value: UInt8) -> String {
        switch selectedFormat {
        case .hex: return String(format: "%02X", value)
        case .decimal: return "\(value)"
        }
    }

    func byteText(_ value: UInt8) -> String { String(format: "%02X", value) }

    private func syncSelectionFromAddress(_ address: Int) {
        let safe = UInt8(max(0, min(255, address)))
        memoryEditAddress = byteText(safe)
        memoryEditValue = byteText(machine.rawMemoryValue(safe))
        breakpointAddressText = byteText(safe)
    }

    private func syncRegisterEditor() {
        registerEditValue = byteText(machine.registerValue(selectedRegister))
        if let reg = inlineEditingRegister {
            inlineRegisterEditText = byteText(machine.registerValue(reg))
        }
    }

    private func normalizeInput(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
    }

    private func parseInputByte(_ text: String) -> UInt8? {
        if let value = UInt8(text, radix: 16) { return value }
        if let value = UInt8(text) { return value }
        return nil
    }
}

struct NeanderMobileOptimizedView: View {
    @StateObject private var vm = NeanderViewModel()
    @State private var selectedSection: MobileSection = .cpu
    @State private var showHelpSheet = false

    private let memoryColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                headerCards
                sectionPicker
                contentSection
                statusBar
            }
            .padding(12)
            .navigationTitle("Neander")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHelpSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle.fill")
                            .foregroundColor(.red)
                    }
                }
            }
            .sheet(isPresented: $showHelpSheet) {
                MobileHelpGuideView()
            }
        }
    }

    private var headerCards: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                smallRegisterCard(title: "ACC", value: vm.formatByte(vm.machine.acc), selected: vm.selectedRegister == .acc) {
                    vm.selectRegister(.acc)
                    selectedSection = .cpu
                }
                smallRegisterCard(title: "PC", value: vm.formatByte(vm.machine.pc), selected: vm.selectedRegister == .pc) {
                    vm.selectRegister(.pc)
                    selectedSection = .cpu
                }
                smallRegisterCard(title: "RI", value: vm.formatByte(vm.machine.ri), selected: vm.selectedRegister == .ri) {
                    vm.selectRegister(.ri)
                    selectedSection = .cpu
                }
            }

            HStack(spacing: 8) {
                smallRegisterCard(title: "REM", value: vm.formatByte(vm.machine.rem), selected: vm.selectedRegister == .rem) {
                    vm.selectRegister(.rem)
                    selectedSection = .cpu
                }
                smallRegisterCard(title: "RDM", value: vm.formatByte(vm.machine.rdm), selected: vm.selectedRegister == .rdm) {
                    vm.selectRegister(.rdm)
                    selectedSection = .cpu
                }
                flagsCard
            }
        }
    }

    private var flagsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Flags")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Label("N", systemImage: vm.machine.flags.n ? "checkmark.circle.fill" : "circle")
                Label("Z", systemImage: vm.machine.flags.z ? "checkmark.circle.fill" : "circle")
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .padding(10)
        .background(Color.gray.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var sectionPicker: some View {
        Picker("Seção", selection: $selectedSection) {
            ForEach(MobileSection.allCases) { section in
                Text(section.rawValue).tag(section)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var contentSection: some View {
        switch selectedSection {
        case .cpu:
            cpuSection
        case .memory:
            memorySection
        case .code:
            codeSection
        case .log:
            logSection
        }
    }

    private var cpuSection: some View {
        ScrollView {
            VStack(spacing: 12) {
                GroupBox("Controles") {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            actionButton(vm.isRunning ? "Stop" : "Run", system: vm.isRunning ? "stop.fill" : "play.fill") {
                                vm.toggleRunStop()
                            }
                            actionButton("1-Step", system: "forward.frame") {
                                vm.step()
                            }
                            actionButton("Reset", system: "arrow.counterclockwise") {
                                vm.resetCPU()
                            }
                        }

                        HStack(spacing: 8) {
                            actionButton(vm.selectedFormat == .hex ? "Hex" : "Dec", system: "number") {
                                vm.selectedFormat = vm.selectedFormat == .hex ? .decimal : .hex
                            }
                            actionButton("BP Sel", system: "flag.fill") {
                                vm.toggleBreakpointAtSelection()
                            }
                            actionButton("Exemplo", system: "arrow.clockwise") {
                                vm.loadDefaultProgram()
                            }
                        }
                    }
                }

                GroupBox("Editor de registrador") {
                    VStack(spacing: 10) {
                        Picker("Registrador", selection: $vm.selectedRegister) {
                            ForEach(EditableRegister.allCases) { reg in
                                Text(reg.rawValue).tag(reg)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: vm.selectedRegister) { _, newValue in
                            vm.selectRegister(newValue)
                        }

                        TextField("00", text: $vm.registerEditValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))

                        HStack(spacing: 8) {
                            actionButton("Aplicar", system: "checkmark") {
                                vm.applyRegisterEdit()
                            }
                            actionButton("+1", system: "plus") {
                                vm.incrementRegister()
                            }
                            actionButton("-1", system: "minus") {
                                vm.decrementRegister()
                            }
                        }
                    }
                }

                GroupBox("Atalhos") {
                    VStack(spacing: 8) {
                        registerQuickRow(.acc)
                        registerQuickRow(.pc)
                        registerQuickRow(.ri)
                        registerQuickRow(.rem)
                        registerQuickRow(.rdm)
                    }
                }
            }
        }
    }

    private var memorySection: some View {
        ScrollView {
            VStack(spacing: 12) {
                GroupBox("Editor de memória") {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("Endereço", text: $vm.memoryEditAddress)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                            TextField("Valor", text: $vm.memoryEditValue)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                        }

                        HStack(spacing: 8) {
                            actionButton("Gravar", system: "square.and.pencil") {
                                vm.writeMemoryFromEditor()
                            }
                            actionButton("+1", system: "plus") {
                                vm.incrementSelectedValue()
                            }
                            actionButton("-1", system: "minus") {
                                vm.decrementSelectedValue()
                            }
                            actionButton("Zero", system: "trash") {
                                vm.clearSelectedValue()
                            }
                        }
                    }
                }

                LazyVGrid(columns: memoryColumns, spacing: 8) {
                    ForEach(0..<256, id: \.self) { rawAddress in
                        let address = UInt8(rawAddress)
                        let isSelected = vm.selectedAddress == rawAddress
                        let isREM = Int(vm.machine.rem) == rawAddress
                        let isBreakpoint = vm.machine.hasBreakpoint(address)
                        let isEditing = vm.inlineEditingMemoryAddress == rawAddress
                        let value = vm.machine.memory[rawAddress]

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(vm.byteText(address))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if isBreakpoint {
                                    Image(systemName: "flag.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }

                            if isEditing {
                                TextField("00", text: $vm.inlineMemoryEditText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.footnote, design: .monospaced))
                                    .onSubmit { vm.commitInlineMemoryEdit() }
                            } else {
                                Text(vm.formatByte(value))
                                    .font(.system(.headline, design: .monospaced))
                                    .onTapGesture(count: 2) {
                                        vm.beginInlineMemoryEdit(at: rawAddress)
                                    }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                        .padding(10)
                        .background(memoryCellColor(isSelected: isSelected, isREM: isREM))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 1.5)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            vm.selectMemoryAddress(rawAddress)
                        }
                        .contextMenu {
                            Button("Editar") { vm.beginInlineMemoryEdit(at: rawAddress) }
                            Button(vm.machine.hasBreakpoint(address) ? "Remover breakpoint" : "Adicionar breakpoint") {
                                vm.selectMemoryAddress(rawAddress)
                                vm.toggleBreakpointAtSelection()
                            }
                        }
                    }
                }
            }
        }
    }

    private var codeSection: some View {
        ScrollView {
            VStack(spacing: 12) {
                GroupBox("Código-fonte") {
                    VStack(spacing: 10) {
                        TextEditor(text: $vm.sourceCode)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 180)
                            .scrollContentBackground(.hidden)
                            .background(Color.gray.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        HStack(spacing: 8) {
                            actionButton("Montar", system: "hammer") {
                                vm.assembleAndLoad()
                            }
                            actionButton("Recarregar", system: "arrow.clockwise") {
                                vm.loadDefaultProgram()
                            }
                        }
                    }
                }

                GroupBox("Instruções") {
                    LazyVStack(spacing: 8) {
                        ForEach(0..<256, id: \.self) { rawAddress in
                            let address = UInt8(rawAddress)
                            let opcode = vm.machine.rawMemoryValue(address)
                            let decoded = vm.machine.decodedInstruction(at: address)
                            let isCurrent = Int(vm.machine.pc) == rawAddress
                            let isSelected = vm.selectedInstructionAddress == rawAddress
                            let isEditing = vm.inlineEditingInstructionAddress == rawAddress
                            let isBreakpoint = vm.machine.hasBreakpoint(address)

                            HStack(spacing: 10) {
                                Text(isCurrent ? "➜" : (isBreakpoint ? "●" : " "))
                                    .foregroundStyle(isBreakpoint ? .red : .secondary)
                                    .frame(width: 16)

                                Text(vm.byteText(address))
                                    .font(.system(.body, design: .monospaced))
                                    .frame(width: 34, alignment: .leading)

                                if isEditing {
                                    TextField("00", text: $vm.inlineInstructionEditText)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.body, design: .monospaced))
                                        .frame(width: 58)
                                        .onSubmit { vm.commitInlineInstructionEdit() }
                                } else {
                                    Text(vm.byteText(opcode))
                                        .font(.system(.body, design: .monospaced))
                                        .frame(width: 38, alignment: .leading)
                                        .onTapGesture(count: 2) {
                                            vm.beginInlineInstructionEdit(at: rawAddress)
                                        }
                                }

                                Text(decoded.text)
                                    .font(.system(.body, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(10)
                            .background(isCurrent ? Color.green.opacity(0.18) : (isSelected ? Color.blue.opacity(0.12) : Color.gray.opacity(0.08)))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.selectInstructionAddress(rawAddress)
                            }
                        }
                    }
                }
            }
        }
    }

    private var logSection: some View {
        ScrollView {
            VStack(spacing: 12) {
                GroupBox("Breakpoint") {
                    HStack(spacing: 8) {
                        TextField("00", text: $vm.breakpointAddressText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        actionButton("Toggle", system: "flag") {
                            vm.toggleBreakpointFromEditor()
                        }
                    }
                }

                GroupBox("Status") {
                    VStack(alignment: .leading, spacing: 6) {
                        statusLine("Instruções", "\(vm.machine.lastSnapshot?.stepNumber ?? 0)")
                        statusLine("Acessos", "\(vm.machine.memoryAccesses)")
                        statusLine("Selecionado", vm.byteText(UInt8(vm.selectedAddress)))
                        statusLine("Ciclo", vm.machine.cycleDescription)
                    }
                }

                GroupBox("Log") {
                    VStack(alignment: .leading, spacing: 8) {
                        if vm.machine.log.isEmpty {
                            Text("Sem eventos ainda")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(vm.machine.log.prefix(120).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.footnote, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
    }

    private var statusBar: some View {
        HStack {
            Text(vm.assemblerMessage.isEmpty ? vm.machine.cycleDescription : vm.assemblerMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            if vm.machine.halted {
                Label("HLT", systemImage: "stop.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 4)
    }

    private func smallRegisterCard(title: String, value: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(.headline, design: .monospaced))
            }
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .padding(10)
            .background(selected ? Color.blue.opacity(0.14) : Color.gray.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func registerQuickRow(_ register: EditableRegister) -> some View {
        let isEditing = vm.inlineEditingRegister == register
        let value = vm.machine.registerValue(register)

        return HStack(spacing: 8) {
            Text(register.rawValue)
                .font(.system(.body, design: .monospaced))
                .frame(width: 44, alignment: .leading)

            if isEditing {
                TextField("00", text: $vm.inlineRegisterEditText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit { vm.commitInlineRegisterEdit() }
            } else {
                Text(vm.formatByte(value))
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture(count: 2) {
                        vm.beginInlineRegisterEdit(register)
                    }
            }

            actionButton("Sel", system: "hand.tap") {
                vm.selectRegister(register)
            }
            .frame(width: 62)
        }
    }

    private func actionButton(_ title: String, system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: system)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.gray)
    }

    private func statusLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
        }
    }

    private func memoryCellColor(isSelected: Bool, isREM: Bool) -> Color {
        if isSelected { return Color.blue.opacity(0.16) }
        if isREM { return Color.yellow.opacity(0.18) }
        return Color.gray.opacity(0.10)
    }
}

struct MobileHelpGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    mobileHelpSection("1. Navegação", [
                        "Use as abas CPU, Memória, Código e Log para acessar cada área.",
                        "Os cartões do topo mostram os registradores principais o tempo todo."
                    ])

                    mobileHelpSection("2. Editar valores", [
                        "Toque uma vez para selecionar memória ou instrução.",
                        "Toque duas vezes no valor para editar inline.",
                        "Também é possível usar os editores centrais de memória e registradores."
                    ])

                    mobileHelpSection("3. Executar", [
                        "Use Run para execução contínua.",
                        "Use 1-Step para avançar uma instrução por vez.",
                        "Use Reset para reiniciar a CPU."
                    ])

                    mobileHelpSection("4. Breakpoints", [
                        "Selecione um endereço e ative o breakpoint.",
                        "A execução para automaticamente quando atingir esse ponto."
                    ])
                }
                .padding(20)
            }
            .navigationTitle("Como usar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fechar") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func mobileHelpSection(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                    Text(line)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.gray.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

#Preview {
    NeanderMobileOptimizedView()
}

//Kauhe Serpa

import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/core/security/intruder_capture_service.dart';
import 'package:math_expressions/math_expressions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

class CalculatorState {
  final String display;
  final bool isVaultUnlocked;
  final VaultType vaultType;
  final String? pendingOperator; // Track if last input was an operator

  CalculatorState({
    this.display = '0', 
    this.isVaultUnlocked = false,
    this.vaultType = VaultType.master,
    this.pendingOperator,
  });

  CalculatorState copyWith({
    String? display, 
    bool? isVaultUnlocked, 
    VaultType? vaultType,
    String? pendingOperator,
    bool clearPendingOperator = false,
  }) {
    return CalculatorState(
      display: display ?? this.display,
      isVaultUnlocked: isVaultUnlocked ?? this.isVaultUnlocked,
      vaultType: vaultType ?? this.vaultType,
      pendingOperator: clearPendingOperator ? null : (pendingOperator ?? this.pendingOperator),
    );
  }
}

class CalculatorViewModel extends Notifier<CalculatorState> {
  int _failedAttempts = 0;
  bool _hasUserInput = false;
  final IntruderCaptureService _intruderService = IntruderCaptureService();

  // All operators used in the display
  static const Set<String> _operators = {'+', '−', '×', '÷'};
  
  @override
  CalculatorState build() {
    return CalculatorState();
  }

  Future<void> onButtonPressed(String label) async {
    if (label == 'AC' || label == 'C') {
      _hasUserInput = false;
      state = state.copyWith(display: '0', clearPendingOperator: true);
    } else if (label == '⌫') {
      _handleBackspace();
    } else if (label == '+/−') {
      _handleNegate();
    } else if (label == '%') {
      _handlePercent();
    } else if (label == '=') {
      await _evaluate();
    } else if (_operators.contains(label)) {
      _handleOperator(label);
    } else {
      _handleNumberOrDecimal(label);
    }
  }

  void _handleBackspace() {
    if (state.display.length > 1) {
      state = state.copyWith(
        display: state.display.substring(0, state.display.length - 1),
        clearPendingOperator: true,
      );
    } else {
      state = state.copyWith(display: '0', clearPendingOperator: true);
    }
  }

  void _handleNegate() {
    if (state.display != '0' && state.display != 'Error') {
      if (state.display.startsWith('-')) {
        state = state.copyWith(display: state.display.substring(1));
      } else {
        state = state.copyWith(display: '-${state.display}');
      }
    }
  }

  void _handlePercent() {
    try {
      double value = double.parse(state.display);
      String result = (value / 100).toString();
      if (result.endsWith('.0')) {
        result = result.substring(0, result.length - 2);
      }
      state = state.copyWith(display: result, clearPendingOperator: true);
    } catch (e) {
      // Ignore if not a valid number
    }
  }

  void _handleOperator(String op) {
    _hasUserInput = true;
    // If display ends with an operator, REPLACE it (no stacking)
    if (state.display.isNotEmpty && _operators.contains(state.display[state.display.length - 1])) {
      // Replace last operator with new one
      state = state.copyWith(
        display: state.display.substring(0, state.display.length - 1) + op,
        pendingOperator: op,
      );
    } else if (state.display == 'Error') {
      // Don't allow operator on error
      return;
    } else {
      // Append operator
      state = state.copyWith(
        display: state.display + op,
        pendingOperator: op,
      );
    }
  }

  void _handleNumberOrDecimal(String label) {
    _hasUserInput = true;
    if (state.display == '0' && label != '.') {
      state = state.copyWith(display: label, clearPendingOperator: true);
    } else if (state.display == 'Error') {
      state = state.copyWith(display: label, clearPendingOperator: true);
    } else {
      state = state.copyWith(display: state.display + label, clearPendingOperator: true);
    }
  }

  Future<void> _evaluate() async {
    final settings = ref.read(settingsProvider);
    final masterCode = settings.masterCode;
    final decoyCode = settings.decoyCode;

    // Check for vault codes
    if (state.display == masterCode) {
      _failedAttempts = 0;
      state = state.copyWith(isVaultUnlocked: true, display: '0', vaultType: VaultType.master);
      return;
    } else if (state.display == decoyCode) {
      _failedAttempts = 0;
      state = state.copyWith(isVaultUnlocked: true, display: '0', vaultType: VaultType.decoy);
      return;
    }

    // Math Evaluation - convert display operators to math operators
    try {
      String expression = state.display
          .replaceAll('×', '*')
          .replaceAll('÷', '/')
          .replaceAll('−', '-');  // CRITICAL: Convert minus sign to hyphen-minus
      
      Parser p = Parser();
      Expression exp = p.parse(expression);
      ContextModel cm = ContextModel();
      double eval = exp.evaluate(EvaluationType.REAL, cm);
      
      String result = eval.toString();
      // Clean up .0 for integers
      if (result.endsWith('.0')) {
        result = result.substring(0, result.length - 2);
      }
      
      final hadUserInput = _hasUserInput;
      _hasUserInput = false;

      state = state.copyWith(display: result, clearPendingOperator: true);

      // Count every = press that didn't unlock the vault as a failed attempt,
      // as long as the user actually typed something.  The operator filter that
      // was here previously let any expression containing +/−/×/÷ bypass the
      // counter entirely — exactly the format the vault PIN uses.
      if (hadUserInput) {
        _handleFailedAttempt();
      }
      
    } catch (e) {
      state = state.copyWith(display: 'Error', clearPendingOperator: true);
    }
  }

  Future<void> _handleFailedAttempt() async {
    final settings = ref.read(settingsProvider);
    if (!settings.intruderSelfieEnabled) return;

    _failedAttempts++;
    if (_failedAttempts >= 3) {
      await _intruderService.captureIntruder();
      _failedAttempts = 0;
    }
  }
  
  void resetLock() {
    state = state.copyWith(isVaultUnlocked: false);
  }
}

final calculatorProvider = NotifierProvider<CalculatorViewModel, CalculatorState>(() {
  return CalculatorViewModel();
});

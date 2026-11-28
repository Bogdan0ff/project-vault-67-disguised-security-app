import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/disguise/viewmodel/calculator_viewmodel.dart';
import 'package:project_vault_67/features/vault/view/vault_screen.dart';

class CalculatorScreen extends ConsumerWidget {
  const CalculatorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(calculatorProvider);

    // Listen for vault unlock
    ref.listen(calculatorProvider, (previous, next) {
      if (next.isVaultUnlocked) {
        ref.read(calculatorProvider.notifier).resetLock();
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => VaultScreen(vaultType: next.vaultType)),
          (route) => route.isFirst,
        );
      }
    });

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: OrientationBuilder(
          builder: (context, orientation) {
            final isLandscape = orientation == Orientation.landscape;
            
            return Column(
              children: [
                // Display Area
                Expanded(
                  flex: isLandscape ? 1 : 1,
                  child: Container(
                    alignment: Alignment.bottomRight,
                    padding: EdgeInsets.symmetric(
                      horizontal: 24, 
                      vertical: isLandscape ? 8 : 24,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        state.display,
                        style: TextStyle(
                          color: const Color(0xFFFFFFFF),
                          fontSize: isLandscape ? 60 : 80,
                          fontWeight: FontWeight.w200,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        textAlign: TextAlign.end,
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
                // Button Grid — strict 4-column × 5-row iOS layout
                Expanded(
                  flex: isLandscape ? 2 : 3,
                  child: _buildButtonGrid(ref, state, isLandscape),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildButtonGrid(WidgetRef ref, CalculatorState state, bool isLandscape) {
    final clearLabel = state.display == '0' ? 'AC' : 'C';
    
    // Native iOS calculator layout: 4 columns × 5 rows
    // Row 0: AC/C, +/−, %, ÷
    // Row 1: 7, 8, 9, ×
    // Row 2: 4, 5, 6, −
    // Row 3: 1, 2, 3, +
    // Row 4: 0 (wide), ., =
    final buttons = [
      [clearLabel, '+/−', '%', '÷'],
      ['7', '8', '9', '×'],
      ['4', '5', '6', '−'],
      ['1', '2', '3', '+'],
      // Bottom row handled separately (0 is double-width)
    ];

    return Padding(
      padding: EdgeInsets.only(
        bottom: isLandscape ? 4 : 8, 
        left: 12, 
        right: 12,
      ),
      child: Column(
        children: [
          // Rows 0-3: standard 4-column rows
          ...buttons.map((row) {
            return Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: isLandscape ? 3 : 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: row.asMap().entries.map((entry) {
                    final colIndex = entry.key;
                    final text = entry.value;
                    
                    _ButtonType type;
                    if (colIndex == 3) {
                      type = _ButtonType.operator;
                    } else if (row == buttons[0]) {
                      type = _ButtonType.function;
                    } else {
                      type = _ButtonType.number;
                    }

                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: _IOSCalculatorButton(
                          text: text,
                          type: type,
                          isLandscape: isLandscape,
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            ref.read(calculatorProvider.notifier).onButtonPressed(text);
                          },
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            );
          }),
          // Row 4: 0 (double width), ., =
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: isLandscape ? 3 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 0 button — takes 2 columns
                  Expanded(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6, right: 6),
                      child: _IOSCalculatorButton(
                        text: '0',
                        type: _ButtonType.number,
                        isLandscape: isLandscape,
                        isWide: true,
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          ref.read(calculatorProvider.notifier).onButtonPressed('0');
                        },
                      ),
                    ),
                  ),
                  // Decimal point
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: _IOSCalculatorButton(
                        text: '.',
                        type: _ButtonType.number,
                        isLandscape: isLandscape,
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          ref.read(calculatorProvider.notifier).onButtonPressed('.');
                        },
                      ),
                    ),
                  ),
                  // Equals (orange operator)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6, right: 6),
                      child: _IOSCalculatorButton(
                        text: '=',
                        type: _ButtonType.operator,
                        isLandscape: isLandscape,
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          ref.read(calculatorProvider.notifier).onButtonPressed('=');
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _ButtonType { number, operator, function }

class _IOSCalculatorButton extends StatelessWidget {
  final String text;
  final _ButtonType type;
  final VoidCallback onPressed;
  final bool isWide;
  final bool isLandscape;

  const _IOSCalculatorButton({
    required this.text,
    required this.type,
    required this.onPressed,
    this.isWide = false,
    this.isLandscape = false,
  });

  @override
  Widget build(BuildContext context) {
    Color backgroundColor;
    Color textColor;

    switch (type) {
      case _ButtonType.operator:
        backgroundColor = const Color(0xFFFF9F0A);
        textColor = const Color(0xFFFFFFFF);
        break;
      case _ButtonType.function:
        backgroundColor = const Color(0xFFA6A6A6);
        textColor = const Color(0xFF000000);
        break;
      case _ButtonType.number:
        backgroundColor = const Color(0xFF333333);
        textColor = const Color(0xFFFFFFFF);
        break;
    }

    final child = Text(
      text,
      style: TextStyle(
        color: textColor,
        fontSize: isLandscape ? 24 : 34,
        fontWeight: FontWeight.w400,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Calculate button size to maintain circle (or pill for wide buttons)
        final buttonHeight = constraints.maxHeight;
        
        return GestureDetector(
          onTap: onPressed,
          child: Container(
            height: buttonHeight,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(isWide ? buttonHeight / 2 : 100),
            ),
            alignment: isWide ? Alignment.centerLeft : Alignment.center,
            padding: isWide ? EdgeInsets.only(left: buttonHeight * 0.4) : EdgeInsets.zero,
            child: child,
          ),
        );
      },
    );
  }
}

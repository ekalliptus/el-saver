import 'package:el_saver/src/core/common_widgets/skeleton_loader.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'DownloadSheetSkeleton uses BlendMode.srcIn shimmer, shows label, and progresses frames',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: false),
          child: Scaffold(
            body: DownloadSheetSkeleton(),
          ),
        ),
      ),
    );

    expect(find.text(AppStrings.fetchingMediaInfo), findsOneWidget);

    final maskFinder = find.descendant(
      of: find.byType(Shimmer),
      matching: find.byType(ShaderMask),
    );
    expect(maskFinder, findsOneWidget);

    final firstMask = tester.widget<ShaderMask>(maskFinder);
    expect(firstMask.blendMode, BlendMode.srcIn);

    final animBuilder = tester.widget<AnimatedBuilder>(
      find.descendant(
        of: find.byType(Shimmer),
        matching: find.byType(AnimatedBuilder),
      ),
    );
    final controller = animBuilder.listenable as Animation<double>;
    final startValue = controller.value;

    await tester.pump(const Duration(milliseconds: 450));
    expect(controller.value, isNot(equals(startValue)));
  });

  testWidgets('Shimmer stops animating when MediaQuery disableAnimations is true',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: DownloadSheetSkeleton(),
          ),
        ),
      ),
    );

    final maskFinder = find.descendant(
      of: find.byType(Shimmer),
      matching: find.byType(ShaderMask),
    );
    expect(maskFinder, findsOneWidget);
    expect(tester.widget<ShaderMask>(maskFinder).blendMode, BlendMode.srcIn);
    expect(
      find.descendant(
        of: find.byType(Shimmer),
        matching: find.byType(AnimatedBuilder),
      ),
      findsNothing,
    );
  });
}

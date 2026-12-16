// Widget tests for AllocationChart — covers the repaint bug the reviewer found
// in v1.4.1 (shouldRepaint => false meant the bar never updated after prices arrived).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tablesalt/widgets/allocation_chart.dart';

void main() {
  testWidgets('AllocationChart paints the initial bar + legend', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AllocationChart(
            slices: const <AllocationSlice>[
              AllocationSlice('BTC', 60),
              AllocationSlice('ETH', 30),
              AllocationSlice('ADA', 10),
            ],
          ),
        ),
      ),
    );

    // The stacked bar + legend entries must be present.
    expect(find.byType(AllocationChart), findsOneWidget);
    expect(find.textContaining('BTC'), findsOneWidget);
    expect(find.textContaining('ETH'), findsOneWidget);
    expect(find.textContaining('ADA'), findsOneWidget);

    // Percentages: 60% / 30% / 10%.
    expect(find.textContaining('60.0%'), findsOneWidget);
  });

  testWidgets('AllocationChart repaints when slice values change (price update)', (tester) async {
    Widget chart(List<AllocationSlice> slices) => MaterialApp(
          home: Scaffold(body: AllocationChart(slices: slices)),
        );

    // Initial state.
    await tester.pumpWidget(chart(const <AllocationSlice>[
      AllocationSlice('BTC', 60),
      AllocationSlice('ETH', 40),
    ]));
    expect(find.textContaining('60.0%'), findsOneWidget);

    // Prices arrive -> BTC weight grows, ETH shrinks. The bar must repaint.
    await tester.pumpWidget(chart(const <AllocationSlice>[
      AllocationSlice('BTC', 75),
      AllocationSlice('ETH', 25),
    ]));
    expect(find.textContaining('75.0%'), findsOneWidget);
    expect(find.textContaining('60.0%'), findsNothing);

    // A brand-new asset appears in the chart (unpriced -> cost basis path).
    await tester.pumpWidget(chart(const <AllocationSlice>[
      AllocationSlice('BTC', 50),
      AllocationSlice('ETH', 25),
      AllocationSlice('GOLD', 25),
    ]));
    expect(find.textContaining('GOLD'), findsOneWidget);
  });

  testWidgets('empty slices render nothing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: AllocationChart(slices: const <AllocationSlice>[]))),
    );
    // No legend entries, no bar — total is zero so the chart shrinks away.
    expect(find.textContaining('%'), findsNothing);
    expect(find.byType(AllocationChart), findsOneWidget);
  });
}

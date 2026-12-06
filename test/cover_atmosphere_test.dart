import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcshelf/widgets/cover_atmosphere.dart';

void main() {
  testWidgets(
    'loaded covers retint paper; switching and removal never retain the old color',
    (tester) async {
      Color? paper;
      Future<void> show(String cover, ImageProvider? image) async {
        await tester.pumpWidget(
          MaterialApp(
            home: CoverAtmosphere(
              cover: cover,
              imageProvider: image,
              child: Builder(
                builder: (context) {
                  paper = Theme.of(context).scaffoldBackgroundColor;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      await show(
        'red',
        MemoryImage(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAIUlEQVR4nGP8z0AaYCJRPcOoBmIAE1GqkMCoBmIAyaEEAEAuAR9UPEsJAAAAAElFTkSuQmCC',
          ),
        ),
      );
      expect(paper!.r, greaterThan(paper!.b));
      await show(
        'blue',
        MemoryImage(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGNkYPjPQApgIkk1w6gG4gATkergYFQDMYDkUAIAPjABH26QQDYAAAAASUVORK5CYII=',
          ),
        ),
      );
      expect(paper!.b, greaterThan(paper!.r));
      await show('', null);
      expect(paper, ThemeData().scaffoldBackgroundColor);
      expect(tester.takeException(), isNull);
    },
  );
}

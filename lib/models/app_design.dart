import 'package:flutter/material.dart';

enum UiDesign { original, material, cupertino }

/// Component language is independent of the user's color/layout extension.
class AppDesign extends ThemeExtension<AppDesign> {
  const AppDesign(this.language);
  final UiDesign language;
  bool get apple => language == UiDesign.cupertino;
  bool get google => language == UiDesign.material;
  bool get original => language == UiDesign.original;
  static AppDesign of(BuildContext context) =>
      Theme.of(context).extension<AppDesign>() ??
      const AppDesign(UiDesign.original);
  @override
  AppDesign copyWith({UiDesign? language}) =>
      AppDesign(language ?? this.language);
  @override
  AppDesign lerp(covariant AppDesign? other, double t) =>
      t < .5 ? this : other ?? this;
}

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/apk_plugin_manifest.dart';

class ApkPluginIcon extends StatelessWidget {
  const ApkPluginIcon({
    super.key,
    required this.descriptor,
    this.bytes,
    this.size = 56,
  });
  final ApkPluginDescriptor descriptor;
  final Uint8List? bytes;
  final double size;

  Widget _fallback() {
    const pairs = [
      [Color(0xfff49b55), Color(0xffd85939)],
      [Color(0xff8c80e9), Color(0xff5443a7)],
      [Color(0xff5fbaa7), Color(0xff287d75)],
      [Color(0xff6c9fde), Color(0xff4162a2)],
    ];
    final index =
        descriptor.package.codeUnits.fold(0, (a, b) => a + b) % pairs.length;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: pairs[index],
        ),
      ),
      child: Center(
        child: Text(
          String.fromCharCode(descriptor.name.runes.first),
          style: TextStyle(
            fontSize: size * .4,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${descriptor.name}图标',
    image: true,
    child: SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * .23),
        child: bytes == null
            ? _fallback()
            : Image.memory(
                bytes!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: 256,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => _fallback(),
              ),
      ),
    ),
  );
}

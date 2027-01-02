// ماسح الكاميرا (موبايل). على ويندوز مفيش كاميرا باركود: بنستخدم قارئ USB (wedge).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:sahla/core/localization/app_localizations.dart';

bool get cameraScanSupported => Platform.isAndroid || Platform.isIOS;

/// بيفتح ورقة سفلية بالكاميرا ويرجّع كل كود يتمسح عبر [onCode] (فلتر التكرار على المستدعي).
Future<void> showCameraScanner(BuildContext context, ValueChanged<String> onCode) {
  if (!cameraScanSupported) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('الكاميرا للموبايل. على الكمبيوتر وصّل قارئ باركود USB.'))));
    return Future<void>.value();
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext c) => SizedBox(height: MediaQuery.of(c).size.height * 0.6, child: CameraScanner(onCode: onCode)),
  );
}

class CameraScanner extends StatefulWidget {
  const CameraScanner({super.key, required this.onCode});
  final ValueChanged<String> onCode;

  @override
  State<CameraScanner> createState() => _CameraScannerState();
}

class _CameraScannerState extends State<CameraScanner> {
  final MobileScannerController _c = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: <Widget>[
      MobileScanner(
        controller: _c,
        onDetect: (BarcodeCapture cap) {
          for (final Barcode b in cap.barcodes) {
            final String? v = b.rawValue;
            if (v != null && v.isNotEmpty) widget.onCode(v);
          }
        },
        errorBuilder: (BuildContext c, MobileScannerException e, Widget? child) => Center(child: Text(context.tr('تعذر فتح الكاميرا. اسمح بالصلاحية من إعدادات الجهاز.'))),
      ),
      PositionedDirectional(
        top: 8,
        end: 8,
        child: IconButton.filledTonal(icon: const Icon(Icons.flash_on), onPressed: () => _c.toggleTorch()),
      ),
      PositionedDirectional(
        top: 8,
        start: 8,
        child: IconButton.filledTonal(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()),
      ),
    ]);
  }
}

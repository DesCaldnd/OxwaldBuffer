import 'package:buffer_core/buffer_core.dart' show Platform;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

IconData platformIcon(Platform p) => switch (p) {
      Platform.PLATFORM_MACOS || Platform.PLATFORM_LINUX => LucideIcons.laptop,
      Platform.PLATFORM_WINDOWS => LucideIcons.monitor,
      Platform.PLATFORM_ANDROID || Platform.PLATFORM_IOS => LucideIcons.smartphone,
      _ => LucideIcons.monitorSmartphone,
    };

String platformName(Platform p) => switch (p) {
      Platform.PLATFORM_MACOS => 'macOS',
      Platform.PLATFORM_WINDOWS => 'Windows',
      Platform.PLATFORM_LINUX => 'Linux',
      Platform.PLATFORM_ANDROID => 'Android',
      Platform.PLATFORM_IOS => 'iOS',
      _ => '',
    };

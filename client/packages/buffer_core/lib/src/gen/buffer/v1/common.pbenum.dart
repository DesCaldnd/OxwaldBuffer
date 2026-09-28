// This is a generated file - do not edit.
//
// Generated from buffer/v1/common.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Kind of clip content. Revealed to the server in plaintext (README §3.5).
class ClipKind extends $pb.ProtobufEnum {
  /// Invalid; rejected by the server.
  static const ClipKind CLIP_KIND_UNSPECIFIED =
      ClipKind._(0, _omitEnumNames ? '' : 'CLIP_KIND_UNSPECIFIED');

  /// UTF-8 text; mime MUST be "text/plain; charset=utf-8".
  static const ClipKind CLIP_KIND_TEXT =
      ClipKind._(1, _omitEnumNames ? '' : 'CLIP_KIND_TEXT');

  /// Encoded image file; mime MUST be one of image/png, image/jpeg,
  /// image/webp, image/gif.
  static const ClipKind CLIP_KIND_IMAGE =
      ClipKind._(2, _omitEnumNames ? '' : 'CLIP_KIND_IMAGE');

  /// (contract v1.2) Hidden metadata: mime MUST be "application/octet-stream";
  /// the real kind (TEXT or IMAGE) and mime are inside the encrypted,
  /// padded plaintext (spec/crypto.md §14). plaintext_size is the padded
  /// size; the server applies the image limit (max_clip_bytes). Mandatory
  /// when NamespaceOptions.hide_metadata is true.
  static const ClipKind CLIP_KIND_OPAQUE =
      ClipKind._(3, _omitEnumNames ? '' : 'CLIP_KIND_OPAQUE');

  static const $core.List<ClipKind> values = <ClipKind>[
    CLIP_KIND_UNSPECIFIED,
    CLIP_KIND_TEXT,
    CLIP_KIND_IMAGE,
    CLIP_KIND_OPAQUE,
  ];

  static final $core.List<ClipKind?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 3);
  static ClipKind? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const ClipKind._(super.value, super.name);
}

/// Client platform, used for the device icon on the "Devices" screen.
class Platform extends $pb.ProtobufEnum {
  /// Unknown platform (accepted, shown with a generic icon).
  static const Platform PLATFORM_UNSPECIFIED =
      Platform._(0, _omitEnumNames ? '' : 'PLATFORM_UNSPECIFIED');

  /// macOS desktop.
  static const Platform PLATFORM_MACOS =
      Platform._(1, _omitEnumNames ? '' : 'PLATFORM_MACOS');

  /// Windows desktop.
  static const Platform PLATFORM_WINDOWS =
      Platform._(2, _omitEnumNames ? '' : 'PLATFORM_WINDOWS');

  /// Linux desktop.
  static const Platform PLATFORM_LINUX =
      Platform._(3, _omitEnumNames ? '' : 'PLATFORM_LINUX');

  /// Android phone or tablet.
  static const Platform PLATFORM_ANDROID =
      Platform._(4, _omitEnumNames ? '' : 'PLATFORM_ANDROID');

  /// iOS / iPadOS.
  static const Platform PLATFORM_IOS =
      Platform._(5, _omitEnumNames ? '' : 'PLATFORM_IOS');

  static const $core.List<Platform> values = <Platform>[
    PLATFORM_UNSPECIFIED,
    PLATFORM_MACOS,
    PLATFORM_WINDOWS,
    PLATFORM_LINUX,
    PLATFORM_ANDROID,
    PLATFORM_IOS,
  ];

  static final $core.List<Platform?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 5);
  static Platform? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const Platform._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');

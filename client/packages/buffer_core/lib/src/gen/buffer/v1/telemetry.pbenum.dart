// This is a generated file - do not edit.
//
// Generated from buffer/v1/telemetry.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Kind of an error report.
class ErrorKind extends $pb.ProtobufEnum {
  static const ErrorKind ERROR_KIND_UNSPECIFIED =
      ErrorKind._(0, _omitEnumNames ? '' : 'ERROR_KIND_UNSPECIFIED');

  /// Uncaught Dart exception (zone / PlatformDispatcher.onError).
  static const ErrorKind ERROR_KIND_DART_EXCEPTION =
      ErrorKind._(1, _omitEnumNames ? '' : 'ERROR_KIND_DART_EXCEPTION');

  /// FlutterError.onError (framework: build, layout, gestures …).
  static const ErrorKind ERROR_KIND_FLUTTER_ERROR =
      ErrorKind._(2, _omitEnumNames ? '' : 'ERROR_KIND_FLUTTER_ERROR');

  /// Uncaught error of a background isolate.
  static const ErrorKind ERROR_KIND_ISOLATE_ERROR =
      ErrorKind._(3, _omitEnumNames ? '' : 'ERROR_KIND_ISOLATE_ERROR');

  /// Native crash of a previous run (Android exit info, MetricKit).
  static const ErrorKind ERROR_KIND_NATIVE_CRASH =
      ErrorKind._(4, _omitEnumNames ? '' : 'ERROR_KIND_NATIVE_CRASH');

  /// Application not responding / hang of a previous run.
  static const ErrorKind ERROR_KIND_ANR =
      ErrorKind._(5, _omitEnumNames ? '' : 'ERROR_KIND_ANR');

  /// Anything else reported by the app (e.g. a caught but unexpected error).
  static const ErrorKind ERROR_KIND_OTHER =
      ErrorKind._(6, _omitEnumNames ? '' : 'ERROR_KIND_OTHER');

  static const $core.List<ErrorKind> values = <ErrorKind>[
    ERROR_KIND_UNSPECIFIED,
    ERROR_KIND_DART_EXCEPTION,
    ERROR_KIND_FLUTTER_ERROR,
    ERROR_KIND_ISOLATE_ERROR,
    ERROR_KIND_NATIVE_CRASH,
    ERROR_KIND_ANR,
    ERROR_KIND_OTHER,
  ];

  static final $core.List<ErrorKind?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 6);
  static ErrorKind? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const ErrorKind._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');

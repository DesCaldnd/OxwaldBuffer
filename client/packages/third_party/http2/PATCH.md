# Vendored package:http2 2.3.1 — receive-window patch

Upstream: https://pub.dev/packages/http2 2.3.1 (BSD-3, see LICENSE), `lib/`
copied verbatim except for the hunks below (marked `PATCH(buffer)`). Used by
`buffer_core` and `client/app` through `dependency_overrides`.

## Why

grpc-dart runs on package:http2, which receives with the HTTP/2 default
windows: 65 535 bytes per stream **and** per connection, with no way to
enlarge the connection window. A download is therefore capped at 64 KiB per
round trip — measured 2.5 MB/s at 20 ms RTT and 0.99 MB/s at 60 ms
(`tool/bench/transfer_bench.dart` in buffer_core).

`ClientSettings.streamWindowSize` exists upstream but is unusable: the local
stream-window mirror only switches to the new value when the peer ACKs our
SETTINGS, so any stream opened before the ACK (grpc starts calls at once)
keeps a 65 535 mirror, the peer sends up to the announced window and the
connection dies with a FLOW_CONTROL_ERROR.

## Diff (3 files, marked `PATCH(buffer)`)

1. `lib/transport.dart`: new optional `Settings.connectionWindowSize`
   (forwarded by `ClientSettings` / `ServerSettings` constructors).
2. `lib/src/connection.dart`, `_setupConnection`, right after the initial
   SETTINGS frame is queued:
   - if `streamWindowSize` is set, `acknowledgedSettings.initialWindowSize`
     is set to it immediately. Safe because our SETTINGS precede every
     stream on the wire, so the peer applies the value to all our streams;
     when the ACK arrives the difference is 0 (no-op).
   - if `connectionWindowSize` is larger than the current connection window,
     the local mirror is raised and one `WINDOW_UPDATE(stream 0, increment)`
     is written (after the preface and SETTINGS).
3. `lib/src/flowcontrol/window_handler.dart`, `IncomingWindowHandler`:
   when the initial window is larger than 65 535, processed bytes are
   returned in one WINDOW_UPDATE once they exceed a quarter of it (2 MiB per
   stream, 4 MiB per connection with buffer_core's 8/16 MiB) instead of two
   13-byte frames per 16 KiB DATA frame. The peer always keeps ≥ 3/4 of the
   window, so this cannot stall; credit left over when a stream ends is
   irrelevant (stream) or below the batch (connection). Raised the Dart raw
   download ceiling on loopback from 95 to 168 MB/s.

Without the new settings (default 65 535 windows) the behaviour is
upstream's.
Memory stays bounded: http2 only returns window for data handed to a
listening, unpaused stream, so a paused consumer buffers at most its window.

## Updating

Copy the new upstream `lib/` over this one, re-apply the hunks above
(`grep -rn "PATCH(buffer)" lib`), bump `version` (`<upstream>+buffer.N`),
and re-run the bench + buffer_core integration tests. Drop the override
once upstream supports a configurable connection window.

## Exact diff against upstream 2.3.1 `lib/`

```diff
diff -ru a/lib/src/connection.dart b/lib/src/connection.dart
--- a/lib/src/connection.dart
+++ b/lib/src/connection.dart
@@ -196,6 +196,26 @@
           message: 'Failed to set initial settings (error: $error).');
     });
 
+    // PATCH(buffer): larger receive windows (see PATCH.md).
+    // Our SETTINGS frame precedes every stream on the wire, so the peer
+    // applies SETTINGS_INITIAL_WINDOW_SIZE to all of our streams. Mirror it
+    // now rather than on ACK: a stream opened before the ACK would keep a
+    // 65535 mirror, and the peer's larger sends would drive it negative
+    // (FLOW_CONTROL_ERROR). On ACK the difference is then 0.
+    var streamWindowSize = settingsObject.streamWindowSize;
+    if (streamWindowSize != null) {
+      acknowledgedSettings.initialWindowSize = streamWindowSize;
+    }
+    // The connection window has no setting: grow it with a WINDOW_UPDATE.
+    var connectionWindowSize = settingsObject.connectionWindowSize;
+    if (connectionWindowSize != null &&
+        connectionWindowSize > _localWindow.size &&
+        connectionWindowSize <= Window.MAX_WINDOW_SIZE) {
+      var increment = connectionWindowSize - _localWindow.size;
+      _localWindow.modify(increment);
+      _frameWriter.writeWindowUpdate(increment, streamId: 0);
+    }
+
     _settingsHandler.onInitialWindowSizeChange.listen((int difference) {
       _catchProtocolErrors(() {
         _streams.processInitialWindowSizeSettingChange(difference);
diff -ru a/lib/src/flowcontrol/window_handler.dart b/lib/src/flowcontrol/window_handler.dart
--- a/lib/src/flowcontrol/window_handler.dart
+++ b/lib/src/flowcontrol/window_handler.dart
@@ -101,12 +101,23 @@
   /// The stream id this window handler is for (is `0` for connection level).
   final int _streamId;
 
+  /// PATCH(buffer): credit is returned once more than [_batch] bytes were
+  /// processed (a quarter of an enlarged initial window) instead of one
+  /// WINDOW_UPDATE per DATA frame. 0 (upstream behaviour) for the default
+  /// 65535 window.
+  final int _batch;
+  int _pending = 0;
+
   IncomingWindowHandler.stream(
-      this._frameWriter, this._localWindow, this._streamId);
+      this._frameWriter, this._localWindow, this._streamId)
+      : _batch = _batchFor(_localWindow);
 
   IncomingWindowHandler.connection(this._frameWriter, this._localWindow)
-      : _streamId = 0;
+      : _streamId = 0,
+        _batch = _batchFor(_localWindow);
 
+  static int _batchFor(Window w) => w.size > (1 << 16) - 1 ? w.size ~/ 4 : 0;
+
   /// The current size for the incoming data window.
   ///
   /// (This should never get negative, otherwise the peer send us more data
@@ -152,11 +163,11 @@
   //  - either stop sending window update frames
   //  - or decreasing the window size
   void dataProcessed(int numberOfBytes) {
-    _localWindow.modify(numberOfBytes);
-
-    // TODO: This can be optimized by delaying the window update to
-    // send one update with a bigger difference than multiple small update
-    // frames.
-    _frameWriter.writeWindowUpdate(numberOfBytes, streamId: _streamId);
+    _pending += numberOfBytes;
+    if (_pending <= _batch) return;
+    var increment = _pending;
+    _pending = 0;
+    _localWindow.modify(increment);
+    _frameWriter.writeWindowUpdate(increment, streamId: _streamId);
   }
 }
diff -ru a/lib/transport.dart b/lib/transport.dart
--- a/lib/transport.dart
+++ b/lib/transport.dart
@@ -23,12 +23,23 @@
   /// streams (defaults to 65535 bytes).
   final int? streamWindowSize;
 
-  const Settings({this.concurrentStreamLimit, this.streamWindowSize});
+  /// PATCH(buffer): the connection-level receive window (defaults to 65535
+  /// bytes, the HTTP/2 initial value). A larger value is announced with a
+  /// WINDOW_UPDATE on stream 0 right after the initial SETTINGS.
+  final int? connectionWindowSize;
+
+  const Settings(
+      {this.concurrentStreamLimit,
+      this.streamWindowSize,
+      this.connectionWindowSize});
 }
 
 /// Settings for a [TransportConnection] a server can make.
 class ServerSettings extends Settings {
-  const ServerSettings({super.concurrentStreamLimit, super.streamWindowSize});
+  const ServerSettings(
+      {super.concurrentStreamLimit,
+      super.streamWindowSize,
+      super.connectionWindowSize});
 }
 
 /// Settings for a [TransportConnection] a client can make.
@@ -39,6 +50,7 @@
   const ClientSettings(
       {super.concurrentStreamLimit,
       super.streamWindowSize,
+      super.connectionWindowSize,
       this.allowServerPushes = false});
 }
```

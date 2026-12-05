import 'dart:async';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'fake_server.dart';

GrpcError _e(int c, ErrorReason r, [Map<String, String> md = const {}]) =>
    apiError(c, r, md);

class FakeAuthService extends AuthServiceBase {
  FakeAuthService(this.s);
  final FakeBufferServer s;

  @override
  Future<GetNamespaceParamsResponse> getNamespaceParams(
    ServiceCall call,
    GetNamespaceParamsRequest request,
  ) async {
    await s.hook('GetNamespaceParams');
    final ns = s.namespaces[request.namespace];
    return GetNamespaceParamsResponse(
      salt: ns?.salt ?? List.filled(16, 7),
      argon2: Argon2Params(
        memoryKib: (ns?.params ?? testArgon).memoryKib,
        iterations: (ns?.params ?? testArgon).iterations,
        parallelism: 1,
      ),
      protocolVersion: 1,
      serverVersion: 'fake',
      contractRevision: s.contractRevision,
    );
  }

  @override
  Future<LoginResponse> login(ServiceCall call, LoginRequest r) async {
    await s.hook('Login');
    final ns = s.namespaces[r.namespace];
    if (ns == null ||
        !constantTimeEquals(await sha256(r.authSecret), ns.verifier)) {
      throw _e(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_INVALID_CREDENTIALS,
      );
    }
    if (r.protocolVersion != 1) {
      throw _e(
        StatusCode.failedPrecondition,
        ErrorReason.ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION,
      );
    }
    // Contract v1.2 signing key (CONTRACT.md §13.3); ignored by old servers.
    final signPub = s.v12 ? r.signingPublicKey : const <int>[];
    final signProof = s.v12 ? r.signingKeyProof : const <int>[];
    if (s.v12) checkSigningKey(signPub, signProof);
    var dev = ns.devices[r.deviceId];
    final family = s.newToken('fam');
    if (dev != null) {
      if (dev.info.revoked) {
        throw _e(
          StatusCode.permissionDenied,
          ErrorReason.ERROR_REASON_DEVICE_REVOKED,
        );
      }
      if (!constantTimeEquals(dev.info.publicKey, r.publicKey)) {
        throw _e(
          StatusCode.alreadyExists,
          ErrorReason.ERROR_REASON_DEVICE_ID_CONFLICT,
        );
      }
      ns.revokedFamilies.addAll(dev.families);
      ns.invalidateSessionsOf(
        r.deviceId,
        SessionInvalidatedReason.SESSION_INVALIDATED_REASON_SUPERSEDED,
        ErrorReason.ERROR_REASON_SESSION_REVOKED,
      );
      dev.info
        ..deviceProof = r.devicePrint()
        ..displayName = r.displayName
        ..clientVersion = r.clientVersion
        ..needsRelogin = false;
      if (signPub.isNotEmpty) {
        dev.info
          ..signingPublicKey = signPub
          ..signingKeyProof = signProof;
      }
      ns.emit(Event(deviceUpdated: DeviceUpdated(device: dev.info)));
    } else {
      if (ns.liveDevices().length >= ns.limits.maxDevices) {
        throw _e(
          StatusCode.resourceExhausted,
          ErrorReason.ERROR_REASON_TOO_MANY_DEVICES,
          {'max_devices': '${ns.limits.maxDevices}'},
        );
      }
      dev = FakeDevice(
        DeviceInfo(
          deviceId: r.deviceId,
          displayName: r.displayName,
          platform: r.platform,
          publicKey: r.publicKey,
          deviceProof: r.deviceProof,
          registeredAt: ts(DateTime.now()),
          lastSeenAt: ts(DateTime.now()),
          clientVersion: r.clientVersion,
          signingPublicKey: signPub.isEmpty ? null : signPub,
          signingKeyProof: signProof.isEmpty ? null : signProof,
        ),
      );
      ns.devices[r.deviceId] = dev;
      ns.emit(Event(deviceJoined: DeviceJoined(device: dev.info)));
    }
    dev.families.add(family);
    if (ns.currentEpoch > 0 && dev.info.keyEpoch < ns.currentEpoch) {
      ns.emit(
        Event(
          keyRequested: KeyRequested(device: dev.info, epoch: ns.currentEpoch),
        ),
        except: r.deviceId,
      );
    }
    return LoginResponse(
      tokens: s.issueTokens(ns, r.deviceId, family),
      deviceId: r.deviceId,
      currentEpoch: ns.currentEpoch,
      devices: ns.liveDevices(),
      limits: ns.limits,
      rotationRequired: ns.rotationRequired,
      serverTime: ts(DateTime.now()),
      protocolVersion: 1,
      options: s.v12 ? ns.options : null,
      minLiveEpoch: s.v12 ? ns.minLiveEpoch : null,
      contractRevision: s.v12 ? s.contractRevision : null,
    );
  }

  @override
  Future<RefreshResponse> refresh(ServiceCall call, RefreshRequest r) async {
    await s.hook('Refresh');
    final t = s.refresh[r.refreshToken];
    if (t == null) {
      throw _e(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_INVALID,
      );
    }
    final ns = s.namespaces[t.ns]!;
    if (ns.revokedFamilies.contains(t.family)) {
      throw _e(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_INVALID,
      );
    }
    if (t.pwv != ns.pwv) {
      throw _e(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_PASSWORD_CHANGED,
      );
    }
    if (t.used) {
      ns.revokedFamilies.add(t.family);
      ns.invalidateSessionsOf(
        t.deviceId,
        SessionInvalidatedReason
            .SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_REUSED,
      );
      throw _e(
        StatusCode.unauthenticated,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_REUSED,
      );
    }
    t.used = true;
    return RefreshResponse(tokens: s.issueTokens(ns, t.deviceId, t.family));
  }

  @override
  Future<LogoutResponse> logout(ServiceCall call, LogoutRequest r) async {
    await s.hook('Logout');
    final (ns, dev) = s.authorize(call);
    ns.revokedFamilies.addAll(dev.families);
    if (r.revokeDevice) {
      s.revokeDevice(ns, dev.info.deviceId, dev.info.deviceId);
    }
    return LogoutResponse();
  }

  @override
  Future<SetPushRegistrationResponse> setPushRegistration(
      ServiceCall call, SetPushRegistrationRequest request) async {
    s.authorize(call);
    await s.hook('SetPushRegistration');
    return SetPushRegistrationResponse();
  }
}

/// Both empty or both 32 bytes (CONTRACT.md §13.3).
void checkSigningKey(List<int> pub, List<int> proof) {
  if (pub.isEmpty && proof.isEmpty) return;
  if (pub.length != 32) {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_KEY_MATERIAL,
      {'field': 'signing_public_key'},
    );
  }
  if (proof.length != 32) {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_KEY_MATERIAL,
      {'field': 'signing_key_proof'},
    );
  }
}

extension on LoginRequest {
  List<int> devicePrint() => deviceProof;
}

class FakeKeyService extends KeyServiceBase {
  FakeKeyService(this.s);

  @override
  Future<RegisterSigningKeyResponse> registerSigningKey(
    ServiceCall call,
    RegisterSigningKeyRequest r,
  ) async {
    if (!s.v12) throw GrpcError.unimplemented('RegisterSigningKey');
    await s.hook('RegisterSigningKey');
    final (ns, me) = s.authorize(call);
    if (r.signingPublicKey.isEmpty && r.signingKeyProof.isEmpty) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_INVALID_KEY_MATERIAL,
        {'field': 'signing_public_key'},
      );
    }
    checkSigningKey(r.signingPublicKey, r.signingKeyProof);
    me.info
      ..signingPublicKey = r.signingPublicKey
      ..signingKeyProof = r.signingKeyProof;
    ns.emit(Event(deviceUpdated: DeviceUpdated(device: me.info)));
    return RegisterSigningKeyResponse(device: me.info);
  }

  @override
  Future<ListEpochsResponse> listEpochs(
    ServiceCall call,
    ListEpochsRequest request,
  ) async {
    if (!s.v12) throw GrpcError.unimplemented('ListEpochs');
    await s.hook('ListEpochs');
    final (ns, _) = s.authorize(call);
    final keys = ns.epochs.keys.toList()..sort();
    return ListEpochsResponse(
      epochs: [for (final k in keys) ns.epochs[k]!],
      currentEpoch: ns.currentEpoch,
      minLiveEpoch: ns.minLiveEpoch,
    );
  }

  final FakeBufferServer s;

  @override
  Future<ListDevicesResponse> listDevices(
    ServiceCall call,
    ListDevicesRequest r,
  ) async {
    await s.hook('ListDevices');
    final (ns, _) = s.authorize(call);
    return ListDevicesResponse(
      devices: r.includeRevoked
          ? [for (final d in ns.devices.values) d.info]
          : ns.liveDevices(),
      currentEpoch: ns.currentEpoch,
      currentEpochInfo: ns.epochs[ns.currentEpoch],
      rotationRequired: ns.rotationRequired,
      minLiveEpoch: s.v12 ? ns.minLiveEpoch : null,
    );
  }

  void _store(FakeNamespace ns, KeyEnvelope e, FakeDevice sender) {
    final full = e.deepCopy()
      ..senderPublicKey = sender.info.publicKey
      ..senderDeviceProof = sender.info.deviceProof
      ..createdAt = ts(DateTime.now());
    ns.envelopes.removeWhere(
      (x) =>
          x.epoch == e.epoch &&
          x.senderDeviceId == e.senderDeviceId &&
          x.recipientDeviceId == e.recipientDeviceId,
    );
    ns.envelopes.add(full);
    final rec = ns.devices[e.recipientDeviceId]!;
    if (rec.info.keyEpoch < e.epoch) rec.info.keyEpoch = e.epoch;
    ns.emit(
      Event(envelopeAvailable: EnvelopeAvailable(envelope: full)),
      only: e.recipientDeviceId,
    );
  }

  void _checkEnvelopes(FakeNamespace ns, FakeDevice me, List<KeyEnvelope> es) {
    for (final e in es) {
      if (e.senderDeviceId != me.info.deviceId) {
        throw _e(
          StatusCode.permissionDenied,
          ErrorReason.ERROR_REASON_SENDER_MISMATCH,
        );
      }
      if (e.hkdfSalt.length != 32 ||
          e.nonce.length != 12 ||
          e.ciphertext.length != 48) {
        throw _e(
          StatusCode.invalidArgument,
          ErrorReason.ERROR_REASON_INVALID_ENVELOPE,
        );
      }
      final rec = ns.devices[e.recipientDeviceId];
      if (rec == null || rec.info.revoked) {
        throw _e(
          StatusCode.notFound,
          ErrorReason.ERROR_REASON_DEVICE_NOT_FOUND,
        );
      }
    }
  }

  @override
  Future<CreateEpochResponse> createEpoch(
    ServiceCall call,
    CreateEpochRequest r,
  ) async {
    await s.hook('CreateEpoch');
    final (ns, me) = s.authorize(call);
    final md = {'current_epoch': '${ns.currentEpoch}'};
    if (r.epoch == ns.currentEpoch) {
      throw _e(
        StatusCode.alreadyExists,
        ErrorReason.ERROR_REASON_EPOCH_ALREADY_EXISTS,
        md,
      );
    }
    if (r.epoch != ns.currentEpoch + 1) {
      throw _e(
        StatusCode.failedPrecondition,
        ErrorReason.ERROR_REASON_EPOCH_NOT_NEXT,
        md,
      );
    }
    _checkEnvelopes(ns, me, r.envelopes);
    final info = EpochInfo(
      epoch: r.epoch,
      createdAt: ts(DateTime.now()),
      createdByDeviceId: me.info.deviceId,
      reason: r.reason,
    );
    ns.currentEpoch = r.epoch;
    ns.epochs[r.epoch] = info;
    ns.rotationRequired = false;
    me.info.keyEpoch = r.epoch;
    ns.emit(Event(epochRotated: EpochRotated(epoch: info)));
    for (final e in r.envelopes) {
      _store(ns, e, me);
    }
    ns.updateMinLiveEpoch();
    return CreateEpochResponse(epoch: info);
  }

  @override
  Future<SubmitEnvelopesResponse> submitEnvelopes(
    ServiceCall call,
    SubmitEnvelopesRequest r,
  ) async {
    await s.hook('SubmitEnvelopes');
    final (ns, me) = s.authorize(call);
    _checkEnvelopes(ns, me, r.envelopes);
    for (final e in r.envelopes) {
      _store(ns, e, me);
    }
    return SubmitEnvelopesResponse(stored: r.envelopes.length);
  }

  @override
  Future<GetEnvelopesResponse> getEnvelopes(
    ServiceCall call,
    GetEnvelopesRequest r,
  ) async {
    await s.hook('GetEnvelopes');
    final (ns, me) = s.authorize(call);
    final list =
        ns.envelopes
            .where(
              (e) =>
                  e.recipientDeviceId == me.info.deviceId &&
                  e.epoch >= r.minEpoch,
            )
            .toList()
          ..sort((a, b) => b.epoch.compareTo(a.epoch));
    return GetEnvelopesResponse(envelopes: list);
  }

  @override
  Future<RequestKeyResponse> requestKey(
    ServiceCall call,
    RequestKeyRequest r,
  ) async {
    await s.hook('RequestKey');
    final (ns, me) = s.authorize(call);
    final epoch = r.epoch == 0 ? ns.currentEpoch : r.epoch;
    if (s.v12 && epoch < ns.minLiveEpoch) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_EPOCH_NOT_FOUND);
    }
    ns.emit(
      Event(
        keyRequested: KeyRequested(device: me.info, epoch: epoch),
      ),
      except: me.info.deviceId,
    );
    final online = ns.subscribers
        .where((x) => x.deviceId != me.info.deviceId)
        .map((x) => x.deviceId)
        .toSet()
        .length;
    return RequestKeyResponse(onlineDevices: online);
  }

  @override
  Future<RevokeDeviceResponse> revokeDevice(
    ServiceCall call,
    RevokeDeviceRequest r,
  ) async {
    await s.hook('RevokeDevice');
    final (ns, me) = s.authorize(call);
    if (r.deviceId == me.info.deviceId) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_CANNOT_REVOKE_SELF,
      );
    }
    if (!ns.devices.containsKey(r.deviceId)) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_DEVICE_NOT_FOUND);
    }
    s.revokeDevice(ns, r.deviceId, me.info.deviceId);
    return RevokeDeviceResponse(rotationRequired: true);
  }

  @override
  Future<RenameDeviceResponse> renameDevice(
    ServiceCall call,
    RenameDeviceRequest r,
  ) async {
    await s.hook('RenameDevice');
    final (ns, _) = s.authorize(call);
    final d = ns.devices[r.deviceId];
    if (d == null) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_DEVICE_NOT_FOUND);
    }
    if (r.displayName.trim().isEmpty) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_INVALID_DISPLAY_NAME,
      );
    }
    d.info.displayName = r.displayName.trim();
    ns.emit(Event(deviceUpdated: DeviceUpdated(device: d.info)));
    return RenameDeviceResponse(device: d.info);
  }
}

class FakeClipService extends ClipServiceBase {
  FakeClipService(this.s);
  final FakeBufferServer s;

  @override
  Future<PinClipResponse> pinClip(ServiceCall call, PinClipRequest r) async {
    if (!s.v12) throw GrpcError.unimplemented('PinClip');
    await s.hook('PinClip');
    final (ns, me) = s.authorize(call);
    final i = ns.clips.indexWhere((c) => c.header.clipId == r.clipId);
    if (i < 0) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_CLIP_NOT_FOUND);
    }
    final c = ns.clips[i];
    if (c.pinned == r.pinned) return PinClipResponse(clip: c);
    if (r.pinned) {
      final max = ns.limits.maxPinned;
      if (max == 0 || ns.clips.where((x) => x.pinned).length >= max) {
        throw _e(
          StatusCode.resourceExhausted,
          ErrorReason.ERROR_REASON_TOO_MANY_PINNED,
          {'max_pinned': '$max'},
        );
      }
      c
        ..pinned = true
        ..pinnedAt = ts(s.now())
        ..pinnedByDeviceId = me.info.deviceId;
    } else {
      c
        ..pinned = false
        ..clearPinnedAt()
        ..clearPinnedByDeviceId();
    }
    _setExpiry(ns, c);
    ns.emit(
      Event(
        clipPinned: ClipPinned(
          clipId: r.clipId,
          pinned: r.pinned,
          byDeviceId: me.info.deviceId,
          clip: c,
        ),
      ),
    );
    if (!r.pinned) ns.evict();
    return PinClipResponse(clip: c);
  }

  /// `expires_at` = earlier of the clip TTL (none while pinned) and the
  /// sensitive expiry (§13.1).
  void _setExpiry(FakeNamespace ns, ClipInfo c) {
    if (!s.v12) return;
    final rx = c.receivedAt.toDateTime();
    DateTime? at;
    if (!c.pinned && ns.limits.clipTtlSeconds > 0) {
      at = rx.add(Duration(seconds: ns.limits.clipTtlSeconds));
    }
    final ttl = c.header.sensitiveTtlSeconds;
    if (ttl > 0) {
      final sat = rx.add(Duration(seconds: ttl));
      if (at == null || sat.isBefore(at)) at = sat;
    }
    if (at == null) {
      c.clearExpiresAt();
    } else {
      c.expiresAt = ts(at);
    }
  }

  @override
  Future<PushResponse> push(
    ServiceCall call,
    Stream<PushRequest> request,
  ) async {
    await s.hook('Push');
    final (ns, me) = s.authorize(call);
    ClipHeader? h;
    List<int>? signature;
    final chunks = <EncryptedChunk>[];
    await for (final m in request) {
      if (h == null) {
        if (!m.hasHeader()) {
          throw _e(
            StatusCode.invalidArgument,
            ErrorReason.ERROR_REASON_INVALID_CLIP_HEADER,
          );
        }
        h = m.header;
        if (ns.currentEpoch == 0) {
          throw _e(
            StatusCode.failedPrecondition,
            ErrorReason.ERROR_REASON_NO_EPOCH,
          );
        }
        if (h.epoch != ns.currentEpoch) {
          throw _e(
            StatusCode.failedPrecondition,
            ErrorReason.ERROR_REASON_STALE_EPOCH,
            {'current_epoch': '${ns.currentEpoch}'},
          );
        }
        if (h.senderDeviceId != me.info.deviceId) {
          throw _e(
            StatusCode.permissionDenied,
            ErrorReason.ERROR_REASON_SENDER_MISMATCH,
          );
        }
        _validateV12(ns, h);
        final limit = h.kind == ClipKind.CLIP_KIND_TEXT
            ? ns.limits.maxTextBytes
            : ns.limits.maxClipBytes;
        if (h.plaintextSize > limit) {
          throw _e(
            StatusCode.resourceExhausted,
            ErrorReason.ERROR_REASON_CLIP_TOO_LARGE,
            {
              'max_bytes': '$limit',
              if (h.kind == ClipKind.CLIP_KIND_OPAQUE) 'kind': 'opaque',
            },
          );
        }
        if (ns.clips.any((c) => c.header.clipId == h!.clipId)) {
          throw _e(
            StatusCode.alreadyExists,
            ErrorReason.ERROR_REASON_CLIP_ALREADY_EXISTS,
          );
        }
        continue;
      }
      if (s.v12 && m.hasSignature()) {
        signature = checkTrailer(
          signature,
          chunks.length,
          h.chunkCount,
          m.signature,
        );
        continue;
      }
      if (signature != null ||
          !m.hasChunk() ||
          m.chunk.index != chunks.length) {
        throw _e(
          StatusCode.invalidArgument,
          ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE,
        );
      }
      chunks.add(m.chunk);
    }
    if (h == null || chunks.length != h.chunkCount) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE,
      );
    }
    final info = ClipInfo(
      header: h,
      receivedAt: ts(DateTime.now()),
      senderDisplayName: me.info.displayName,
      ciphertextSize: h.plaintextSize + Int64(16 * h.chunkCount),
      senderPlatform: me.info.platform,
      signed: signature != null ? true : null,
    );
    _setExpiry(ns, info);
    ns.clips.insert(0, info);
    ns.clipChunks[h.clipId] = chunks;
    if (signature != null) ns.clipSignatures[h.clipId] = signature;
    ns.emit(Event(clipAdded: ClipAdded(clip: info)));
    ns.evict();
    return PushResponse(clip: info);
  }

  @override
  Stream<FetchResponse> fetch(ServiceCall call, FetchRequest request) async* {
    await s.hook('Fetch');
    final (ns, _) = s.authorize(call);
    ns.fetchIncludeSignature.add(request.includeSignature);
    final sub = s.fetchSubstitute[request.clipId];
    final info = sub != null
        ? ns.clips.where((c) => c.header.clipId == sub).firstOrNull
        : request.clipId.isEmpty
        ? (ns.clips.isEmpty ? null : ns.clips.first)
        : ns.clips.where((c) => c.header.clipId == request.clipId).firstOrNull;
    if (info == null) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_CLIP_NOT_FOUND);
    }
    final chunks = List.of(ns.clipChunks[info.header.clipId]!);
    final sig = ns.clipSignatures[info.header.clipId];
    s.fetchSnapshots++;
    final hold = s.holdFetch;
    if (hold != null) await hold;
    yield FetchResponse(info: info);
    for (final c in chunks) {
      yield FetchResponse(chunk: c);
    }
    if (s.v12 && request.includeSignature && sig != null) {
      yield FetchResponse(
        signature: ContentSignature(signature: ns.tamperSignature ?? sig),
      );
    }
    for (final m in ns.fetchExtra) {
      yield m;
    }
  }

  @override
  Future<ListHistoryResponse> listHistory(
    ServiceCall call,
    ListHistoryRequest request,
  ) async {
    await s.hook('ListHistory');
    final (ns, _) = s.authorize(call);
    final l = request.limit == 0 ? ns.clips : ns.clips.take(request.limit);
    final res = ListHistoryResponse(clips: l);
    s.listHistorySnapshots++;
    final hold = s.holdListHistory;
    if (hold != null) await hold;
    return res;
  }

  @override
  Future<DeleteClipResponse> deleteClip(
    ServiceCall call,
    DeleteClipRequest request,
  ) async {
    await s.hook('DeleteClip');
    final (ns, me) = s.authorize(call);
    final before = ns.clips.length;
    ns.clips.removeWhere((c) => c.header.clipId == request.clipId);
    if (ns.clips.length == before) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_CLIP_NOT_FOUND);
    }
    ns.clipChunks.remove(request.clipId);
    ns.clipSignatures.remove(request.clipId);
    ns.emit(
      Event(
        clipDeleted: ClipDeleted(
          clipId: request.clipId,
          reason: ClipDeletedReason.CLIP_DELETED_REASON_USER,
          deletedByDeviceId: me.info.deviceId,
        ),
      ),
    );
    ns.updateMinLiveEpoch();
    return DeleteClipResponse();
  }
}

/// Validates a signature trailer (CONTRACT.md §13.3): only once, directly
/// after the last chunk, 64 bytes. Returns the stored signature.
List<int> checkTrailer(
  List<int>? have,
  int received,
  int chunkCount,
  ContentSignature sig,
) {
  if (have != null || received != chunkCount) {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE,
    );
  }
  if (sig.signature.length != 64) {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_SIGNATURE,
      {'field': 'signature'},
    );
  }
  return sig.signature;
}

/// Contract v1.2 header rules (kind/mime whitelist, sensitive TTL,
/// hide_metadata).
void _validateV12(FakeNamespace ns, ClipHeader h) {
  if (!ns.v12) {
    if (h.kind == ClipKind.CLIP_KIND_OPAQUE ||
        h.sensitiveTtlSeconds != 0 ||
        (h.kind == ClipKind.CLIP_KIND_TEXT && h.mime != textMime)) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_INVALID_CLIP_HEADER,
      );
    }
    return;
  }
  try {
    validateClipKindMime(h.kind, h.mime);
  } on CryptoFormatException {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_CLIP_HEADER,
      {'field': 'mime'},
    );
  }
  final ttl = h.sensitiveTtlSeconds;
  if (ttl != 0 && (ttl < 10 || ttl > 86400)) {
    throw _e(
      StatusCode.invalidArgument,
      ErrorReason.ERROR_REASON_INVALID_CLIP_HEADER,
      {'field': 'sensitive_ttl_seconds'},
    );
  }
  if (ns.options.hideMetadata && h.kind != ClipKind.CLIP_KIND_OPAQUE) {
    throw _e(
      StatusCode.failedPrecondition,
      ErrorReason.ERROR_REASON_OPAQUE_REQUIRED,
    );
  }
}

class FakeEventService extends EventServiceBase {
  FakeEventService(this.s);
  final FakeBufferServer s;

  @override
  Stream<Event> subscribe(ServiceCall call, SubscribeRequest request) async* {
    await s.hook('Subscribe');
    final (ns, me) = s.authorize(call);
    final token =
        s.access[call.clientMetadata!['authorization']!.substring(7)]!;
    final sub = Subscriber(me.info.deviceId, token.family);
    final wasOnline = ns.subscribers.any((x) => x.deviceId == me.info.deviceId);
    ns.subscribers.add(sub);
    final resumed =
        request.resumeGeneration == ns.generation &&
        request.resumeAfterSeq > Int64.ZERO &&
        (ns.log.isEmpty || ns.log.first.seq <= request.resumeAfterSeq + 1);
    yield Event(
      seq: Int64.ZERO,
      at: ts(DateTime.now()),
      welcome: Welcome(
        generation: ns.generation,
        resumed: resumed,
        latestSeq: Int64(ns.seq),
        currentEpoch: ns.currentEpoch,
        rotationRequired: ns.rotationRequired,
        heartbeatIntervalSeconds: ns.limits.heartbeatIntervalSeconds,
        minLiveEpoch: s.v12 ? ns.minLiveEpoch : null,
        options: s.v12 ? ns.options : null,
        limits: s.v12 ? ns.limits : null,
      ),
    );
    if (resumed) {
      for (final e in ns.log.where((e) => e.seq > request.resumeAfterSeq)) {
        yield e;
      }
    }
    me.info.online = true;
    if (!wasOnline) {
      ns.emit(
        Event(
          presenceChanged: PresenceChanged(
            deviceId: me.info.deviceId,
            online: true,
          ),
        ),
      );
    }
    if (ns.currentEpoch > 0 && me.info.keyEpoch < ns.currentEpoch) {
      ns.emit(
        Event(
          keyRequested: KeyRequested(device: me.info, epoch: ns.currentEpoch),
        ),
        except: me.info.deviceId,
      );
    }
    try {
      yield* sub.controller.stream;
    } finally {
      ns.subscribers.remove(sub);
      if (!ns.subscribers.any((x) => x.deviceId == me.info.deviceId)) {
        me.info.online = false;
      }
    }
  }
}

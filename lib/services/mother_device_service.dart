import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../security/pin_hasher.dart';

enum MotherLockStatus {
  inactive,
  activeHere,
  lockedElsewhere,
}

class MotherLockInfo {
  final MotherLockStatus status;
  final String ownerUid;
  final String ownerEmail;
  final String deviceId;

  const MotherLockInfo({
    required this.status,
    required this.ownerUid,
    required this.ownerEmail,
    required this.deviceId,
  });
}

class MotherLockException implements Exception {
  final String code;
  final String message;

  const MotherLockException(this.code, this.message);

  @override
  String toString() => message;
}

class MotherDeviceService {
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  MotherDeviceService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  String? _cachedDeviceId;

  File _deviceIdFile() {
    return File('/data/data/com.team.app/files/mother_device_id.txt');
  }

  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }
    try {
      final file = _deviceIdFile();
      if (await file.exists()) {
        final existing = (await file.readAsString()).trim();
        if (existing.isNotEmpty) {
          _cachedDeviceId = existing;
          return existing;
        }
      }
      final platformPrefix = kIsWeb ? 'web' : Platform.operatingSystem;
      final generated =
          '${platformPrefix}_${DateTime.now().microsecondsSinceEpoch}_${identityHashCode(this)}';
      await file.parent.create(recursive: true);
      await file.writeAsString(generated, flush: true);
      _cachedDeviceId = generated;
      return generated;
    } catch (_) {
      final fallback = 'dev_${DateTime.now().microsecondsSinceEpoch}';
      _cachedDeviceId = fallback;
      return fallback;
    }
  }

  String _requestDocId(String uid, String deviceId) {
    final safeDevice = deviceId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${uid}_$safeDevice';
  }

  DocumentReference> _vaultRef(String vaultId) {
    return _db.collection('account_vaults').doc(vaultId);
  }

  CollectionReference> get _rootRequestsCol {
    return _db.collection('access_requests');
  }

  Stream<MotherLockInfo> watchMotherLock({required String vaultId}) async* {
    final myDeviceId = await getOrCreateDeviceId();
    yield* _vaultRef(vaultId).snapshots().map((snap) {
      final data = snap.data() ?? const <String, dynamic>{};
      final locked = data['motherLockEnabled'] == true;
      final ownerUid = (data['ownerUid'] ?? '').toString();
      final ownerEmail = (data['ownerEmail'] ?? '').toString();
      final motherDeviceId = (data['motherDeviceId'] ?? '').toString();

      if (!locked || motherDeviceId.isEmpty) {
        return MotherLockInfo(
          status: MotherLockStatus.inactive,
          ownerUid: ownerUid,
          ownerEmail: ownerEmail,
          deviceId: motherDeviceId,
        );
      }

      return MotherLockInfo(
        status: motherDeviceId == myDeviceId
            ? MotherLockStatus.activeHere
            : MotherLockStatus.lockedElsewhere,
        ownerUid: ownerUid,
        ownerEmail: ownerEmail,
        deviceId: motherDeviceId,
      );
    });
  }

  Future<bool> hasUnlockPin({required String vaultId}) async {
    final snap = await _vaultRef(vaultId).get();
    final hash = (snap.data()?['motherPinHash'] ?? '').toString();
    return hash.isNotEmpty;
  }

  Future<void> toggleLock({
    required User user,
    required String vaultId,
    required bool enable,
    String? pin,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final ref = _vaultRef(vaultId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? const <String, dynamic>{};
      final existingOwnerUid = (data['ownerUid'] ?? '').toString();
      if (existingOwnerUid.isNotEmpty && existingOwnerUid != user.uid) {
        throw const MotherLockException(
          'NOT_OWNER_ACCOUNT',
          'لا يمكنك تعديل قفل مستودع يخص حساباً آخر.',
        );
      }

      final locked = data['motherLockEnabled'] == true;
      final currentMotherDevice = (data['motherDeviceId'] ?? '').toString();

      if (enable) {
        if (locked &&
            currentMotherDevice.isNotEmpty &&
            currentMotherDevice != deviceId) {
          throw const MotherLockException(
            'LOCKED_BY_OTHER',
            'الهاتف الأم مفعّل بالفعل على جهاز آخر.',
          );
        }
        if (pin != null && pin.isNotEmpty && !PinHasher.isValid(pin)) {
          throw const MotherLockException(
            'INVALID_PIN',
            'رمز الحماية يجب أن يكون من 6 إلى 12 رقماً.',
          );
        }

        final payload = <String, dynamic>{
          'ownerUid': user.uid,
          'ownerEmail': user.email ?? '',
          'motherLockEnabled': true,
          'motherDeviceId': deviceId,
          'motherUpdatedAt': FieldValue.serverTimestamp(),
        };
        if (pin != null && pin.isNotEmpty) {
          payload['motherPinHash'] = PinHasher.hash(pin);
        }
        tx.set(ref, payload, SetOptions(merge: true));
      } else {
        if (locked &&
            currentMotherDevice.isNotEmpty &&
            currentMotherDevice != deviceId) {
          throw const MotherLockException(
            'NOT_OWNER_DEVICE',
            'فقط الهاتف الأم يمكنه إلغاء القفل.',
          );
        }
        tx.set(
          ref,
          <String, dynamic>{
            'motherLockEnabled': false,
            'motherDeviceId': '',
            'motherUpdatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      }
    });
  }

  Future<void> forceUnlock({
    required User user,
    required String vaultId,
    String pin = '',
  }) async {
    final ref = _vaultRef(vaultId);
    final snap = await ref.get();
    final data = snap.data() ?? const <String, dynamic>{};
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid != user.uid) {
      throw const MotherLockException(
        'NOT_OWNER_ACCOUNT',
        'سجّل الدخول بحساب المالك لفك القفل.',
      );
    }

    final savedHash = (data['motherPinHash'] ?? '').toString();
    if (savedHash.isNotEmpty) {
      if (!PinHasher.verify(pin, savedHash)) {
        throw const MotherLockException(
          'WRONG_PIN',
          'رمز الحماية غير صحيح.',
        );
      }
    }

    await ref.set(
      <String, dynamic>{
        'motherLockEnabled': false,
        'motherDeviceId': '',
        'motherUnlockedBy': user.uid,
        'motherUpdatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  Future<void> submitAccessRequest({
    required User user,
    String vaultId = '',
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final targetVaultId = vaultId.isNotEmpty ? vaultId : 'acc_${user.uid}';
    final docId = _requestDocId(user.uid, deviceId);

    await _rootRequestsCol.doc(docId).set(
      <String, dynamic>{
        'requesterUid': user.uid,
        'requesterEmail': user.email ?? '',
        'deviceId': deviceId,
        'vaultId': targetVaultId,
        'status': 'pending',
        'requestedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  Stream?> watchAccessRequestForDevice({
    String vaultId = '',
    required String deviceId,
  }) async* {
    final user = _auth.currentUser;
    if (user == null) {
      yield null;
      return;
    }
    final resolvedDeviceId =
        deviceId.isNotEmpty ? deviceId : await getOrCreateDeviceId();
    final docId = _requestDocId(user.uid, resolvedDeviceId);

    yield* _rootRequestsCol.doc(docId).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) return null;
      return <String, dynamic>{
        'id': snap.id,
        ...snap.data()!,
      };
    });
  }

  Stream<List>> watchPendingAccessRequests({
    String vaultId = '',
  }) {
    return _rootRequestsCol
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((d) => <String, dynamic>{'id': d.id, ...d.data()})
          .toList();
      list.sort((a, b) {
        final ta = a['requestedAt'];
        final tb = b['requestedAt'];
        if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
        return 0;
      });
      return list;
    });
  }

  Stream<List>> watchAllAccessRequests({
    String vaultId = '',
  }) {
    return _rootRequestsCol.snapshots().map((snap) {
      final list = snap.docs
          .map((d) => <String, dynamic>{'id': d.id, ...d.data()})
          .toList();
      list.sort((a, b) {
        final ta = a['requestedAt'];
        final tb = b['requestedAt'];
        if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
        return 0;
      });
      return list;
    });
  }

  Future<void> reviewAccessRequest({
    String vaultId = '',
    required String requestId,
    required bool approve,
  }) async {
    final reviewer = _auth.currentUser;
    if (reviewer == null) {
      throw const MotherLockException(
        'NOT_OWNER_ACCOUNT',
        'يجب تسجيل الدخول بحساب المالك.',
      );
    }

    final reqRef = _rootRequestsCol.doc(requestId);
    final reqSnap = await reqRef.get();
    final reqData = reqSnap.data() ?? const <String, dynamic>{};
    final requesterUid = (reqData['requesterUid'] ?? '').toString();
    final newStatus = approve ? 'approved' : 'rejected';

    final batch = _db.batch();
    batch.update(reqRef, <String, dynamic>{
      'status': newStatus,
      'reviewedByUid': reviewer.uid,
      'reviewedByEmail': reviewer.email ?? '',
      'reviewedAt': FieldValue.serverTimestamp(),
    });

    if (approve && requesterUid.isNotEmpty) {
      batch.set(
        _db.collection('activated_users').doc(requesterUid),
        <String, dynamic>{
          'active': true,
          'approvedByUid': reviewer.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    }
    await batch.commit();
  }

  Future<void> deleteAccessRequest({
    String vaultId = '',
    required String requestId,
  }) async {
    await _rootRequestsCol.doc(requestId).delete();
  }
}

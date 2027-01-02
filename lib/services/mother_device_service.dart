import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../core/industry/industry_engine.dart';
import '../core/industry/industry_type.dart';
import '../security/pin_hasher.dart';

typedef DocMap = Map<String, dynamic>;
typedef DocList = List<DocMap>;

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
  final String primaryMotherDeviceId;
  final bool canAdminUnlockHere;
  final String branchId;
  final String branchName;
  final IndustryType industryType;

  const MotherLockInfo({
    required this.status,
    required this.ownerUid,
    required this.ownerEmail,
    required this.deviceId,
    this.primaryMotherDeviceId = '',
    this.canAdminUnlockHere = false,
    this.branchId = 'main_branch',
    this.branchName = 'المخزن الرئيسي',
    this.industryType = IndustryType.general,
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
    final cached = _cachedDeviceId;
    if (cached != null && cached.isNotEmpty) {
      return cached;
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

  String _resolveVaultId(String vaultId, {String? uid}) {
    if (vaultId.isNotEmpty) return vaultId;
    final currentUid = uid ?? _auth.currentUser?.uid ?? '';
    return currentUid.isNotEmpty ? 'acc_$currentUid' : 'acc_default';
  }

  DocumentReference<DocMap> _vaultRef(String vaultId) {
    return _db.collection('account_vaults').doc(vaultId);
  }

  CollectionReference<DocMap> _vaultRequestsCol(String vaultId) {
    return _vaultRef(vaultId).collection('access_requests');
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  void _bindSessionSafe({
    required String branchId,
    required String branchName,
    required IndustryType industryType,
    required bool isOwner,
    String? deviceId,
  }) {
    IndustrySessionController.instance.bindActivatedDevice(
      branchId: branchId.isNotEmpty ? branchId : 'main_branch',
      branchName: branchName.isNotEmpty ? branchName : 'المخزن الرئيسي',
      industryType: industryType,
      isOwner: isOwner,
      deviceId: deviceId,
    );
  }

  Future<void> ensureMotherRegistered({
    required User user,
    required String vaultId,
    String branchId = 'main_branch',
    String branchName = 'المخزن الرئيسي',
    IndustryType industryType = IndustryType.general,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final ref = _vaultRef(_resolveVaultId(vaultId, uid: user.uid));

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? <String, dynamic>{};
      final existingOwnerUid = (data['ownerUid'] ?? '').toString();
      if (existingOwnerUid.isNotEmpty && existingOwnerUid != user.uid) {
        return;
      }

      final primaryMotherDevice =
          (data['primaryMotherDeviceId'] ?? '').toString();
      if (primaryMotherDevice.isNotEmpty) {
        return;
      }

      tx.set(
        ref,
        <String, dynamic>{
          'ownerUid': user.uid,
          'ownerEmail': user.email ?? '',
          'motherLockEnabled': true,
          'motherDeviceId': deviceId,
          'primaryMotherDeviceId': deviceId,
          'branchId': branchId,
          'branchName': branchName,
          'industryType': industryType.code,
          'motherUpdatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    });

    _bindSessionSafe(
      branchId: branchId,
      branchName: branchName,
      industryType: industryType,
      isOwner: true,
      deviceId: deviceId,
    );
  }

  Stream<MotherLockInfo> watchMotherLock({required String vaultId}) async* {
    final myDeviceId = await getOrCreateDeviceId();
    final resolvedVaultId = _resolveVaultId(vaultId);
    yield* _vaultRef(resolvedVaultId).snapshots().map((snap) {
      final data = snap.data() ?? <String, dynamic>{};
      final locked = data['motherLockEnabled'] == true;
      final ownerUid = (data['ownerUid'] ?? '').toString();
      final ownerEmail = (data['ownerEmail'] ?? '').toString();
      final motherDeviceId = (data['motherDeviceId'] ?? '').toString();
      final primaryMotherDeviceId =
          (data['primaryMotherDeviceId'] ?? motherDeviceId).toString();
      final branchId = (data['branchId'] ?? 'main_branch').toString();
      final branchName = (data['branchName'] ?? 'المخزن الرئيسي').toString();
      final industryType =
          IndustryType.fromCode(data['industryType']?.toString());

      final isFirstMotherDevice = primaryMotherDeviceId.isEmpty ||
          primaryMotherDeviceId == myDeviceId;

      if (!locked || motherDeviceId.isEmpty) {
        if (isFirstMotherDevice) {
          _bindSessionSafe(
            branchId: branchId,
            branchName: branchName,
            industryType: industryType,
            isOwner: true,
            deviceId: myDeviceId,
          );
        }
        return MotherLockInfo(
          status: MotherLockStatus.inactive,
          ownerUid: ownerUid,
          ownerEmail: ownerEmail,
          deviceId: motherDeviceId,
          primaryMotherDeviceId: primaryMotherDeviceId,
          canAdminUnlockHere: isFirstMotherDevice,
          branchId: branchId,
          branchName: branchName,
          industryType: industryType,
        );
      }

      final activeHere = motherDeviceId == myDeviceId;
      if (activeHere) {
        _bindSessionSafe(
          branchId: branchId,
          branchName: branchName,
          industryType: industryType,
          isOwner: isFirstMotherDevice,
          deviceId: myDeviceId,
        );
      }
      return MotherLockInfo(
        status: activeHere
            ? MotherLockStatus.activeHere
            : MotherLockStatus.lockedElsewhere,
        ownerUid: ownerUid,
        ownerEmail: ownerEmail,
        deviceId: motherDeviceId,
        primaryMotherDeviceId: primaryMotherDeviceId,
        canAdminUnlockHere: activeHere && isFirstMotherDevice,
        branchId: branchId,
        branchName: branchName,
        industryType: industryType,
      );
    });
  }

  Future<bool> hasUnlockPin({required String vaultId}) async {
    final snap = await _vaultRef(_resolveVaultId(vaultId)).get();
    final hash = (snap.data()?['motherPinHash'] ?? '').toString();
    return hash.isNotEmpty;
  }

  Future<void> toggleLock({
    required User user,
    required String vaultId,
    required bool enable,
    String? pin,
    String? branchId,
    String? branchName,
    IndustryType? industryType,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final ref = _vaultRef(_resolveVaultId(vaultId, uid: user.uid));

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? <String, dynamic>{};
      final existingOwnerUid = (data['ownerUid'] ?? '').toString();
      if (existingOwnerUid.isNotEmpty && existingOwnerUid != user.uid) {
        throw const MotherLockException(
          'NOT_OWNER_ACCOUNT',
          'لا يمكنك تعديل قفل مستودع يخص حساباً آخر.',
        );
      }

      final locked = data['motherLockEnabled'] == true;
      final currentMotherDevice = (data['motherDeviceId'] ?? '').toString();
      final primaryMotherDevice =
          (data['primaryMotherDeviceId'] ?? currentMotherDevice).toString();

      if (primaryMotherDevice.isNotEmpty &&
          primaryMotherDevice != deviceId) {
        throw const MotherLockException(
          'NOT_PRIMARY_MOTHER_DEVICE',
          'هذا الجهاز ثانوي/ثالثي ولا يملك صلاحية تعديل قفل الهاتف الأم.',
        );
      }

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
          'primaryMotherDeviceId':
              primaryMotherDevice.isNotEmpty ? primaryMotherDevice : deviceId,
          'motherUpdatedAt': FieldValue.serverTimestamp(),
        };
        if (branchId != null && branchId.isNotEmpty) {
          payload['branchId'] = branchId;
        }
        if (branchName != null && branchName.isNotEmpty) {
          payload['branchName'] = branchName;
        }
        if (industryType != null) {
          payload['industryType'] = industryType.code;
        }
        if (pin != null && pin.isNotEmpty) {
          final salt = PinHasher.newSalt();
          payload['motherPinSalt'] = salt;
          payload['motherPinHash'] = PinHasher.hash(pin, salt);
        }
        tx.set(ref, payload, SetOptions(merge: true));
      } else {
        if (locked &&
            currentMotherDevice.isNotEmpty &&
            currentMotherDevice != deviceId) {
          throw const MotherLockException(
            'NOT_OWNER_DEVICE',
            'فقط الهاتف الأم الأول يمكنه إلغاء القفل.',
          );
        }
        tx.set(
          ref,
          <String, dynamic>{
            'motherLockEnabled': false,
            'motherDeviceId': '',
            'primaryMotherDeviceId':
                primaryMotherDevice.isNotEmpty ? primaryMotherDevice : deviceId,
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
    final deviceId = await getOrCreateDeviceId();
    final ref = _vaultRef(_resolveVaultId(vaultId, uid: user.uid));
    final snap = await ref.get();
    final data = snap.data() ?? <String, dynamic>{};
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid != user.uid) {
      throw const MotherLockException(
        'NOT_OWNER_ACCOUNT',
        'سجّل الدخول بحساب المالك لفك القفل.',
      );
    }

    final currentMotherDevice = (data['motherDeviceId'] ?? '').toString();
    final primaryMotherDevice =
        (data['primaryMotherDeviceId'] ?? currentMotherDevice).toString();

    if (primaryMotherDevice.isNotEmpty && primaryMotherDevice != deviceId) {
      throw const MotherLockException(
        'NOT_PRIMARY_MOTHER_DEVICE',
        'لا يمكن للجهاز الثالثي فك القفل الإداري؛ الصلاحية للهاتف الأم الأول فقط.',
      );
    }

    final savedHash = (data['motherPinHash'] ?? '').toString();
    final savedSalt = (data['motherPinSalt'] ?? '').toString();
    if (savedHash.isNotEmpty) {
      if (savedSalt.isEmpty || !PinHasher.isValid(pin)) {
        throw const MotherLockException(
          'WRONG_PIN',
          'رمز الحماية غير صحيح.',
        );
      }
      final candidateHash = PinHasher.hash(pin, savedSalt);
      if (!_constantTimeEquals(candidateHash, savedHash)) {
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
    String deviceName = '',
    String code = '',
    String branchId = '',
    String branchName = '',
    IndustryType? industryType,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final targetVaultId = _resolveVaultId(vaultId, uid: user.uid);

    try {
      final vaultSnap = await _vaultRef(targetVaultId).get();
      final vaultData = vaultSnap.data() ?? <String, dynamic>{};
      final primaryMother =
          (vaultData['primaryMotherDeviceId'] ?? vaultData['motherDeviceId'] ?? '')
              .toString()
              .trim();
      if (primaryMother.isNotEmpty && primaryMother == deviceId) {
        return;
      }
    } catch (_) {}

    final docId = _requestDocId(user.uid, deviceId);

    final payload = <String, dynamic>{
      'requesterUid': user.uid,
      'requesterEmail': user.email ?? '',
      'deviceId': deviceId,
      'deviceName': deviceName,
      'vaultId': targetVaultId,
      'status': 'pending',
      'requestedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (code.trim().isNotEmpty) {
      payload['code'] = code.trim();
    }
    if (branchId.trim().isNotEmpty) {
      payload['branchId'] = branchId.trim();
    }
    if (branchName.trim().isNotEmpty) {
      payload['branchName'] = branchName.trim();
    }
    if (industryType != null) {
      payload['industryType'] = industryType.code;
    }

    await _vaultRequestsCol(targetVaultId).doc(docId).set(
          payload,
          SetOptions(merge: true),
        );
  }

  Stream<DocMap?> watchAccessRequestForDevice({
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
    final targetVaultId = _resolveVaultId(vaultId, uid: user.uid);
    final docId = _requestDocId(user.uid, resolvedDeviceId);

    yield* _vaultRequestsCol(targetVaultId).doc(docId).snapshots().map((snap) {
      final raw = snap.data();
      if (!snap.exists || raw == null) return null;
      final out = <String, dynamic>{'id': snap.id};
      out.addAll(raw);

      if ((out['status'] ?? '').toString() == 'approved') {
        _bindSessionSafe(
          branchId: (out['branchId'] ?? 'main_branch').toString(),
          branchName: (out['branchName'] ?? 'المخزن الرئيسي').toString(),
          industryType: IndustryType.fromCode(out['industryType']?.toString()),
          isOwner: false,
          deviceId: resolvedDeviceId,
        );
      }
      return out;
    });
  }

  DocList _sortByRequestedAtDesc(QuerySnapshot<DocMap> snap) {
    final list = <DocMap>[];
    for (final d in snap.docs) {
      final row = <String, dynamic>{'id': d.id};
      row.addAll(d.data());
      list.add(row);
    }
    list.sort((a, b) {
      final ta = a['requestedAt'] ?? a['updatedAt'];
      final tb = b['requestedAt'] ?? b['updatedAt'];
      if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
      return 0;
    });
    return list;
  }

  Stream<DocList> _watchFilteredRequests({
    required String vaultId,
    required bool pendingOnly,
  }) async* {
    final targetVaultId = _resolveVaultId(vaultId);
    final myDeviceId = await getOrCreateDeviceId();

    String primaryMotherId = '';
    try {
      final vaultSnap = await _vaultRef(targetVaultId).get();
      final data = vaultSnap.data() ?? <String, dynamic>{};
      primaryMotherId =
          (data['primaryMotherDeviceId'] ?? data['motherDeviceId'] ?? '')
              .toString()
              .trim();
    } catch (_) {}

    final Query<DocMap> query = pendingOnly
        ? _vaultRequestsCol(targetVaultId)
            .where('status', isEqualTo: 'pending')
        : _vaultRequestsCol(targetVaultId);

    yield* query.snapshots().map((snap) {
      final sorted = _sortByRequestedAtDesc(snap);
      return sorted.where((req) {
        final reqDeviceId = (req['deviceId'] ?? '').toString().trim();
        if (reqDeviceId.isEmpty) return true;
        if (primaryMotherId.isNotEmpty && reqDeviceId == primaryMotherId) {
          return false;
        }
        if (reqDeviceId == myDeviceId) {
          return false;
        }
        return true;
      }).toList();
    });
  }

  Stream<DocList> watchPendingAccessRequests({
    String vaultId = '',
  }) {
    return _watchFilteredRequests(vaultId: vaultId, pendingOnly: true);
  }

  Stream<DocList> watchAllAccessRequests({
    String vaultId = '',
  }) {
    return _watchFilteredRequests(vaultId: vaultId, pendingOnly: false);
  }

  Future<void> reviewAccessRequest({
    String vaultId = '',
    required String requestId,
    required bool approve,
    String? branchId,
    String? branchName,
    IndustryType? industryType,
  }) async {
    final reviewer = _auth.currentUser;
    if (reviewer == null) {
      throw const MotherLockException(
        'NOT_OWNER_ACCOUNT',
        'يجب تسجيل الدخول بحساب المدير.',
      );
    }

    final targetVaultId = _resolveVaultId(vaultId, uid: reviewer.uid);
    final reqRef = _vaultRequestsCol(targetVaultId).doc(requestId);
    final reqSnap = await reqRef.get();
    final reqData = reqSnap.data() ?? <String, dynamic>{};
    final requesterUid = (reqData['requesterUid'] ?? '').toString();
    if (requesterUid.isNotEmpty && requesterUid != reviewer.uid) {
      throw const MotherLockException(
        'NOT_OWNER_ACCOUNT',
        'لا يمكنك الموافقة على جهاز يخص حساباً آخر.',
      );
    }
    final requesterEmail = (reqData['requesterEmail'] ?? '').toString();
    final deviceId = (reqData['deviceId'] ?? '').toString();
    final resolvedBranchId =
        (branchId ?? reqData['branchId'] ?? 'main_branch').toString();
    final resolvedBranchName =
        (branchName ?? reqData['branchName'] ?? 'المخزن الرئيسي').toString();
    final resolvedIndustry = industryType ??
        IndustryType.fromCode(reqData['industryType']?.toString());
    final newStatus = approve ? 'approved' : 'rejected';

    await reqRef.update(<String, dynamic>{
      'status': newStatus,
      'branchId': resolvedBranchId,
      'branchName': resolvedBranchName,
      'industryType': resolvedIndustry.code,
      'reviewedByUid': reviewer.uid,
      'reviewedByEmail': reviewer.email ?? '',
      'reviewedAt': FieldValue.serverTimestamp(),
    });

    if (approve && requesterUid.isNotEmpty && deviceId.isNotEmpty) {
      try {
        await _db
            .collection('device_activations')
            .doc('${deviceId}_$requesterUid')
            .set(
          <String, dynamic>{
            'deviceId': deviceId,
            'uid': requesterUid,
            'email': requesterEmail,
            'branchId': resolvedBranchId,
            'branchName': resolvedBranchName,
            'industryType': resolvedIndustry.code,
            'status': 'approved',
            'reviewedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      } catch (_) {}
    }

    if (approve && requesterUid.isNotEmpty) {
      try {
        await _db.collection('activated_users').doc(requesterUid).set(
          <String, dynamic>{
            'active': true,
            'branchId': resolvedBranchId,
            'branchName': resolvedBranchName,
            'industryType': resolvedIndustry.code,
            'approvedByUid': reviewer.uid,
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      } catch (_) {}
    }
  }

  Future<void> deleteAccessRequest({
    String vaultId = '',
    required String requestId,
  }) async {
    final targetVaultId = _resolveVaultId(vaultId);
    await _vaultRequestsCol(targetVaultId).doc(requestId).delete();
  }

  Future<void> reviewInventoryChangeRequest({
    required String vaultId,
    required String changeRequestId,
    required bool approve,
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final vaultRef = _vaultRef(_resolveVaultId(vaultId));
    final changeRef = vaultRef.collection('change_requests').doc(changeRequestId);

    await _db.runTransaction((tx) async {
      final vaultSnap = await tx.get(vaultRef);
      final vaultData = vaultSnap.data() ?? <String, dynamic>{};
      final currentMotherDevice =
          (vaultData['motherDeviceId'] ?? '').toString();
      final primaryMotherDevice =
          (vaultData['primaryMotherDeviceId'] ?? currentMotherDevice).toString();

      if (primaryMotherDevice.isNotEmpty && primaryMotherDevice != deviceId) {
        throw const MotherLockException(
          'NOT_PRIMARY_MOTHER_DEVICE',
          'فقط الهاتف الأم الأول يمكنه قبول أو رفض تعديلات المخزون.',
        );
      }

      final changeSnap = await tx.get(changeRef);
      if (!changeSnap.exists) return;
      final changeData = changeSnap.data() ?? <String, dynamic>{};

      if (approve) {
        final proposedPayload = changeData['payload'];
        if (proposedPayload is Map<String, dynamic>) {
          tx.set(
            vaultRef,
            <String, dynamic>{
              ...proposedPayload,
              'lastApprovedChangeId': changeRequestId,
              'updatedAt': FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );
        }
      }

      tx.update(changeRef, <String, dynamic>{
        'status': approve ? 'approved' : 'rejected',
        'reviewedByDeviceId': deviceId,
        'reviewedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}

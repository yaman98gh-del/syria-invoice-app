import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'pin_hasher.dart';

typedef VaultMap = Map<String, dynamic>;
typedef VaultList = List<VaultMap>;
typedef VaultQuery = QuerySnapshot<VaultMap>;

enum MotherLockStatus { inactive, activeHere, lockedElsewhere }

class MotherLockInfo {
  final MotherLockStatus status;
  final String motherDeviceId;
  final String ownerUid;
  final String ownerEmail;

  const MotherLockInfo({
    required this.status,
    required this.motherDeviceId,
    required this.ownerUid,
    required this.ownerEmail,
  });
}

class MotherLockException extends StateError {
  final String code;

  MotherLockException(this.code, String message) : super(message);

  @override
  String toString() => message;
}

class MotherDeviceService {
  static const String _primaryFilesDir = '/data/data/com.team.app/files';
  static const String _idFileName = 'taim_device_id.txt';

  static const int maxPinAttempts = 5;
  static const Duration pinLockout = Duration(minutes: 15);

  final FirebaseFirestore _db;
  String _deviceId = '';
  Future<String>? _pendingDeviceId;
  bool _persisted = false;

  MotherDeviceService({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  String get deviceId => _deviceId;

  Future<String> getOrCreateDeviceId() {
    if (_deviceId.isNotEmpty && _persisted) {
      return Future<String>.value(_deviceId);
    }
    return _pendingDeviceId ??=
        _loadDeviceId().whenComplete(() => _pendingDeviceId = null);
  }

  Future<String> _loadDeviceId() async {
    final candidates = <String>[
      _primaryFilesDir,
      '${Directory.systemTemp.parent.path}/files',
    ];

    for (final dir in candidates) {
      try {
        final file = File('$dir/$_idFileName');
        if (await file.exists()) {
          final existing = (await file.readAsString()).trim();
          if (existing.isNotEmpty) {
            _persisted = true;
            return _deviceId = existing;
          }
        }
      } on FileSystemException {
        continue;
      }
    }

    if (_deviceId.isEmpty) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
      _deviceId = 'dev_${stamp}_$suffix';
    }

    for (final dir in candidates) {
      try {
        final file = File('$dir/$_idFileName');
        await file.parent.create(recursive: true);
        await file.writeAsString(_deviceId, flush: true);
        _persisted = true;
        break;
      } on FileSystemException {
        continue;
      }
    }

    return _deviceId;
  }

  DocumentReference<VaultMap> _vaultRef(String vaultId) {
    return _db.collection('account_vaults').doc(vaultId);
  }

  String _readString(VaultMap data, String key) {
    return (data[key] ?? '').toString().trim();
  }

  Stream<MotherLockInfo> watchMotherLock({required String vaultId}) async* {
    final devId = await getOrCreateDeviceId();
    yield* _vaultRef(vaultId).snapshots().map((snap) {
      final data = snap.data() ?? <String, dynamic>{};
      final mother = _readString(data, 'motherDeviceId');
      final status = mother.isEmpty
          ? MotherLockStatus.inactive
          : mother == devId
              ? MotherLockStatus.activeHere
              : MotherLockStatus.lockedElsewhere;
      return MotherLockInfo(
        status: status,
        motherDeviceId: mother,
        ownerUid: _readString(data, 'ownerUid'),
        ownerEmail: _readString(data, 'ownerEmail'),
      );
    });
  }

  StreamSubscription<VaultQuery>
      subscribePendingRequests({
    required String vaultId,
    required void Function(VaultList requests) onData,
    void Function(Object error)? onError,
  }) {
    return _vaultRef(vaultId)
        .collection('change_requests')
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .listen(
      (snap) => onData(_docsToList(snap)),
      onError: (Object error) => onError?.call(error),
    );
  }

  Future<String> toggleLock({
    required User user,
    required String vaultId,
    required bool enable,
    String? pin,
  }) async {
    final devId = await getOrCreateDeviceId();
    if (enable && !_persisted) {
      throw MotherLockException(
        'DEVICE_ID_NOT_SAVED',
        'تعذّر حفظ معرّف الجهاز، لذلك لم يتم تفعيل الهاتف الأم.',
      );
    }
    if (enable && !PinHasher.isValid(pin ?? '')) {
      throw MotherLockException(
        'INVALID_PIN',
        'رمز الحماية يجب أن يكون من 6 إلى 12 رقماً.',
      );
    }
    final ref = _vaultRef(vaultId);
    final salt = enable ? PinHasher.newSalt() : '';
    final pinHash = enable ? PinHasher.hash(pin!, salt) : '';

    final rejection = await _db.runTransaction<String>((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? <String, dynamic>{};
      final currentMother = _readString(data, 'motherDeviceId');

      if (enable && currentMother.isNotEmpty && currentMother != devId) {
        return 'LOCKED_BY_OTHER';
      }
      if (!enable && currentMother != devId) {
        return 'NOT_OWNER_DEVICE';
      }

      tx.set(
        ref,
        <String, dynamic>{
          'ownerUid': user.uid,
          'ownerEmail': user.email ?? '',
          'motherDeviceId': enable ? devId : '',
          if (enable) 'unlockPinHash': pinHash,
          if (enable) 'unlockPinSalt': salt,
          if (enable) 'pinFailedCount': 0,
          if (enable) 'pinLockedUntil': 0,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      return '';
    });

    if (rejection == 'LOCKED_BY_OTHER') {
      throw MotherLockException(
        rejection,
        'رُفض التفعيل: يوجد هاتف أم آخر مفعّل لهذا الحساب.',
      );
    }
    if (rejection == 'NOT_OWNER_DEVICE') {
      throw MotherLockException(
        rejection,
        'رُفض الإلغاء: لا يمكن فك القفل إلا من الهاتف الأم نفسه.',
      );
    }

    return enable
        ? 'تم تفعيل هذا الهاتف كهاتف أم وحُجب التفعيل عن باقي الأجهزة.'
        : 'تم إلغاء قفل الهاتف الأم.';
  }

  Future<bool> hasUnlockPin({required String vaultId}) async {
    final snap = await _vaultRef(vaultId).get(
      const GetOptions(source: Source.server),
    );
    final data = snap.data() ?? <String, dynamic>{};
    return _readString(data, 'unlockPinHash').isNotEmpty;
  }

  Future<String> forceUnlock({
    required User user,
    required String vaultId,
    String pin = '',
  }) async {
    final ref = _vaultRef(vaultId);

    final outcome = await _db.runTransaction<String>((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? <String, dynamic>{};
      final ownerUid = _readString(data, 'ownerUid');

      if (ownerUid.isNotEmpty && ownerUid != user.uid) {
        return 'NOT_OWNER_ACCOUNT';
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final lockedUntil = (data['pinLockedUntil'] as num?)?.toInt() ?? 0;
      if (now < lockedUntil) return 'TOO_MANY_ATTEMPTS';

      final storedHash = _readString(data, 'unlockPinHash');
      final salt = _readString(data, 'unlockPinSalt');
      if (storedHash.isNotEmpty && PinHasher.hash(pin, salt) != storedHash) {
        final failed = ((data['pinFailedCount'] as num?)?.toInt() ?? 0) + 1;
        final block = failed >= maxPinAttempts;
        tx.set(
          ref,
          <String, dynamic>{
            'pinFailedCount': block ? 0 : failed,
            'pinLockedUntil':
                block ? now + pinLockout.inMilliseconds : 0,
          },
          SetOptions(merge: true),
        );
        return block ? 'TOO_MANY_ATTEMPTS' : 'WRONG_PIN';
      }

      tx.set(
        ref,
        <String, dynamic>{
          'ownerUid': user.uid,
          'ownerEmail': user.email ?? '',
          'motherDeviceId': '',
          'pinFailedCount': 0,
          'pinLockedUntil': 0,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      return '';
    });

    if (outcome == 'NOT_OWNER_ACCOUNT') {
      throw MotherLockException(
        outcome,
        'رُفض فك القفل: سجّل الدخول بحساب مالك الهاتف الأم.',
      );
    }
    if (outcome == 'WRONG_PIN') {
      throw MotherLockException(outcome, 'رمز الحماية غير صحيح.');
    }
    if (outcome == 'TOO_MANY_ATTEMPTS') {
      throw MotherLockException(
        outcome,
        'محاولات خاطئة كثيرة. أعد المحاولة بعد 15 دقيقة.',
      );
    }

    return 'تم فك قفل الهاتف الأم إدارياً.';
  }

  Future<void> submitChangeRequest({
    required User user,
    required String vaultId,
    required String warehouseId,
    required String action,
    required VaultMap payload,
  }) async {
    final devId = await getOrCreateDeviceId();
    await _vaultRef(vaultId)
        .collection('change_requests')
        .add(<String, dynamic>{
      'action': action,
      'warehouseId': warehouseId,
      'requesterDeviceId': devId,
      'requesterEmail': user.email ?? '',
      'status': 'pending',
      'payload': payload,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> reviewChangeRequest({
    required String vaultId,
    required String reqId,
    required bool approve,
  }) async {
    final devId = await getOrCreateDeviceId();
    final vaultRef = _vaultRef(vaultId);
    final reqRef = vaultRef.collection('change_requests').doc(reqId);

    await _db.runTransaction<void>((tx) async {
      final reqSnap = await tx.get(reqRef);
      final req = reqSnap.data();
      if (req == null || req['status'] != 'pending') return;

      if (!approve) {
        tx.update(reqRef, <String, dynamic>{
          'status': 'rejected',
          'reviewedByDeviceId': devId,
          'reviewedAt': FieldValue.serverTimestamp(),
        });
        return;
      }

      final vaultSnap = await tx.get(vaultRef);
      final data = vaultSnap.data() ?? <String, dynamic>{};
      final rawWarehouses = _extractMapList(data['warehouses']);

      final wId = (req['warehouseId'] ?? 'w1').toString();
      final wIdx = rawWarehouses.indexWhere((w) => w['id'] == wId);
      if (wIdx == -1) return;

      final items = _extractMapList(rawWarehouses[wIdx]['items']);
      final action = (req['action'] ?? '').toString();
      final payload = _extractMap(req['payload']);

      if (action == 'add_item') {
        items.add(payload);
      } else if (action == 'update_item') {
        final idx = items.indexWhere((p) => p['id'] == payload['id']);
        if (idx != -1) items[idx] = payload;
      } else if (action == 'delete_item') {
        items.removeWhere((p) => p['id'] == payload['id']);
      } else if (action == 'restock') {
        final idx = items.indexWhere((p) => p['id'] == payload['id']);
        if (idx != -1) {
          final oldQty = _toDouble(items[idx]['quantity']);
          final addQty = _toDouble(payload['addQty']);
          items[idx]['quantity'] = oldQty + addQty;
        }
      }

      rawWarehouses[wIdx]['items'] = items;
      tx.set(
        vaultRef,
        <String, dynamic>{
          'warehouses': rawWarehouses,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      tx.update(reqRef, <String, dynamic>{
        'status': 'approved',
        'reviewedByDeviceId': devId,
        'reviewedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  String accessRequestDocId(String deviceId) {
    return deviceId.trim().replaceAll('/', '_');
  }

  CollectionReference<VaultMap> _accessRequests(String vaultId) {
    return _vaultRef(vaultId).collection('access_requests');
  }

  Stream<VaultMap?> watchAccessRequestForDevice({
    required String vaultId,
    String? deviceId,
  }) async* {
    final devId = deviceId ?? await getOrCreateDeviceId();
    yield* _accessRequests(vaultId)
        .doc(accessRequestDocId(devId))
        .snapshots()
        .map((snap) {
      final data = snap.data();
      if (data == null) return null;
      return <String, dynamic>{...data, 'id': snap.id};
    });
  }

  Future<void> submitAccessRequest({
    required User user,
    required String vaultId,
    String deviceName = '',
  }) async {
    final devId = await getOrCreateDeviceId();
    final ref = _accessRequests(vaultId).doc(accessRequestDocId(devId));

    await _db.runTransaction<void>((tx) async {
      final snap = await tx.get(ref);
      final status = snap.data()?['status'];
      if (status == 'approved' || status == 'pending') return;

      tx.set(ref, <String, dynamic>{
        'deviceId': devId,
        'deviceName': deviceName.trim(),
        'requesterUid': user.uid,
        'requesterEmail': user.email ?? '',
        'status': 'pending',
        'requestedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Stream<VaultList> watchPendingAccessRequests({
    required String vaultId,
  }) {
    return _accessRequests(vaultId)
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map(_docsToList);
  }

  Stream<VaultList> watchAllAccessRequests({
    required String vaultId,
  }) {
    return _accessRequests(vaultId).snapshots().map(_docsToList);
  }

  Future<void> reviewAccessRequest({
    required String vaultId,
    required String requestId,
    required bool approve,
  }) async {
    final devId = await getOrCreateDeviceId();
    final ref = _accessRequests(vaultId).doc(requestId);

    final allowed = await _db.runTransaction<bool>((tx) async {
      final vault = await tx.get(_vaultRef(vaultId));
      final request = await tx.get(ref);
      final data = vault.data() ?? <String, dynamic>{};
      if (_readString(data, 'motherDeviceId') != devId) return false;
      if (request.data() == null) return true;

      tx.update(ref, <String, dynamic>{
        'status': approve ? 'approved' : 'rejected',
        'reviewedByDeviceId': devId,
        'reviewedAt': FieldValue.serverTimestamp(),
      });
      return true;
    });

    if (!allowed) _throwNotMother();
  }

  Future<void> deleteAccessRequest({
    required String vaultId,
    required String requestId,
  }) async {
    final devId = await getOrCreateDeviceId();
    final ref = _accessRequests(vaultId).doc(requestId);

    final allowed = await _db.runTransaction<bool>((tx) async {
      final vault = await tx.get(_vaultRef(vaultId));
      final data = vault.data() ?? <String, dynamic>{};
      if (_readString(data, 'motherDeviceId') != devId) return false;
      tx.delete(ref);
      return true;
    });

    if (!allowed) _throwNotMother();
  }

  Never _throwNotMother() {
    throw MotherLockException(
      'NOT_MOTHER_DEVICE',
      'هذه العملية متاحة من الهاتف الأم فقط.',
    );
  }

  VaultList _docsToList(
    VaultQuery snap,
  ) {
    return <VaultMap>[
      for (final doc in snap.docs)
        <String, dynamic>{...doc.data(), 'id': doc.id},
    ];
  }

  VaultList _extractMapList(dynamic raw) {
    final out = <VaultMap>[];
    if (raw is Iterable) {
      for (final entry in raw) {
        if (entry is Map) {
          out.add(VaultMap.from(entry));
        }
      }
    }
    return out;
  }

  VaultMap _extractMap(dynamic raw) {
    if (raw is Map) {
      return VaultMap.from(raw);
    }
    return <String, dynamic>{};
  }

  double _toDouble(dynamic raw) {
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? 0.0;
  }
}

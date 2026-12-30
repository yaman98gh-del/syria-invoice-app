import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class MotherDeviceService {
  final FirebaseFirestore _db;
  String _deviceId = '';

  MotherDeviceService({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  String get deviceId => _deviceId;

  Future<String> getOrCreateDeviceId() async {
    if (_deviceId.isNotEmpty) return _deviceId;
    final file = File('/data/data/com.team.app/files/taim_device_id.txt');
    try {
      if (await file.exists()) {
        final existing = (await file.readAsString()).trim();
        if (existing.isNotEmpty) {
          _deviceId = existing;
          return _deviceId;
        }
      }
      await file.parent.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      _deviceId = 'dev_${stamp}_$pid';
      await file.writeAsString(_deviceId, flush: true);
    } catch (_) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      _deviceId = 'dev_mem_$stamp';
    }
    return _deviceId;
  }

  StreamSubscription<QuerySnapshot>>
      subscribePendingRequests({
    required String vaultId,
    required void Function(List> requests) onData,
  }) {
    return _db
        .collection('account_vaults')
        .doc(vaultId)
        .collection('change_requests')
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .listen((snap) {
      final list = >[];
      for (final d in snap.docs) {
        final m = Map<String, dynamic>.from(d.data());
        m['id'] = d.id;
        list.add(m);
      }
      onData(list);
    });
  }

  Future<String> toggleLock({
    required User user,
    required String vaultId,
    required bool enable,
  }) async {
    final devId = await getOrCreateDeviceId();
    final ref = _db.collection('account_vaults').doc(vaultId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final data = snap.data() ?? <String, dynamic>{};
      final currentMother = (data['motherDeviceId'] ?? '').toString().trim();

      if (enable) {
        if (currentMother.isNotEmpty && currentMother != devId) {
          throw StateError('LOCKED_BY_OTHER');
        }
        tx.set(
          ref,
          <String, dynamic>{
            'ownerUid': user.uid,
            'ownerEmail': user.email,
            'motherDeviceId': devId,
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      } else {
        if (currentMother.isNotEmpty && currentMother != devId) {
          throw StateError('NOT_OWNER_DEVICE');
        }
        tx.set(
          ref,
          <String, dynamic>{
            'motherDeviceId': '',
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      }
    });

    return enable
        ? 'تم تفعيل هذا الهاتف كهاتف أم وحُجب التفعيل عن باقي الأجهزة.'
        : 'تم إلغاء قفل الهاتف الأم.';
  }

  Future<void> submitChangeRequest({
    required User user,
    required String vaultId,
    required String warehouseId,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    final devId = await getOrCreateDeviceId();
    await _db
        .collection('account_vaults')
        .doc(vaultId)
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
    final vaultRef = _db.collection('account_vaults').doc(vaultId);
    final reqRef = vaultRef.collection('change_requests').doc(reqId);

    await _db.runTransaction((tx) async {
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

  List> _extractMapList(dynamic raw) {
    final out = >[];
    if (raw is Iterable) {
      for (final entry in raw) {
        if (entry is Map) {
          out.add(Map<String, dynamic>.from(entry));
        }
      }
    }
    return out;
  }

  Map<String, dynamic> _extractMap(dynamic raw) {
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return <String, dynamic>{};
  }

  double _toDouble(dynamic raw) {
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? 0.0;
  }
}

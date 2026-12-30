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
    final file = File('/data/data/team_app/files/taim_device_id.txt');
    try {
      if (await file.exists()) {
        final existing = (await file.readAsString()).trim();
        if (existing.isNotEmpty) {
          _deviceId = existing;
          return _deviceId;
        }
      }
      await file.parent.create(recursive: true);
      _deviceId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${pid}';
      await file.writeAsString(_deviceId, flush: true);
    } catch (_) {
      _deviceId = 'dev_mem_${DateTime.now().millisecondsSinceEpoch}';
    }
    return _deviceId;
  }

  StreamSubscription<QuerySnapshot>> subscribePendingRequests({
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
      final list = snap.docs.map((d) {
        final m = Map<String, dynamic>.from(d.data());
        m['id'] = d.id;
        return m;
      }).toList();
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
      final rawWarehouses = (data['warehouses'] as List<dynamic>? ?? const <dynamic>[])
          .whereType()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final wId = (req['warehouseId'] ?? 'w1').toString();
      final wIdx = rawWarehouses.indexWhere((w) => w['id'] == wId);
      if (wIdx == -1) return;

      final items = (rawWarehouses[wIdx]['items'] as List<dynamic>? ?? const <dynamic>[])
          .whereType()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final action = (req['action'] ?? '').toString();
      final payload =
          Map<String, dynamic>.from(req['payload'] as Map? ?? const <String, dynamic>{});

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
          final oldQty = (items[idx]['quantity'] as num?)?.toDouble() ?? 0;
          final addQty = (payload['addQty'] as num?)?.toDouble() ?? 0;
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
}

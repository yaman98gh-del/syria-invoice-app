import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../app_settings.dart';
import '../services/mother_device_service.dart';

class ActivationGate extends StatefulWidget {
  final String? firebaseInitError;
  final Widget child;

  const ActivationGate({
    super.key,
    required this.firebaseInitError,
    required this.child,
  });

  static final ValueNotifier<bool> isAdmin = ValueNotifier<bool>(false);

  @override
  State<ActivationGate> createState() => _ActivationGateState();
}

class _ActivationGateState extends State<ActivationGate> {
  final MotherDeviceService _motherService = MotherDeviceService();

  StreamSubscription<User?>? _authSub;
  StreamSubscription<DocumentSnapshot>>? _ownerSub;
  StreamSubscription?>? _accessReqSub;
  StreamSubscription<DocumentSnapshot>>? _legacyDeviceSub;
  User? _user;
  String _deviceId = '';
  String? _ownerUid;
  Map<String, dynamic>? _activation;
  bool _activationChecked = false;
  bool _busy = false;
  String? _error;

  bool get _isOwner => _user != null && _ownerUid == _user!.uid;

  bool get _allowed =>
      _isOwner || (_ownerUid != null && _activation?['status'] == 'approved');

  String get _vaultId => 'acc_${_user!.uid}';

  DocumentReference> get _legacyDeviceRef =>
      FirebaseFirestore.instance
          .collection('device_activations')
          .doc('${_deviceId}_${_user!.uid}');

  @override
  void initState() {
    super.initState();
    if (widget.firebaseInitError == null) {
      _authSub = FirebaseAuth.instance.authStateChanges().listen(_onUser);
    }
  }

  Future<void> _onUser(User? user) async {
    await _ownerSub?.cancel();
    await _accessReqSub?.cancel();
    await _legacyDeviceSub?.cancel();
    if (!mounted) return;
    setState(() {
      _user = user;
      _ownerUid = null;
      _activation = null;
      _activationChecked = false;
      _error = null;
    });
    _refresh();
    if (user == null) return;

    _deviceId = await _motherService.getOrCreateDeviceId();
    if (!mounted || _user?.uid != user.uid) return;

    _ownerSub = FirebaseFirestore.instance
        .collection('app_config')
        .doc('owner')
        .snapshots(includeMetadataChanges: true)
        .listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      _ownerUid = (doc.data()?['uid'] ?? '').toString();
      _refresh();
    }, onError: _fail);

    final vaultId = 'acc_${user.uid}';
    _accessReqSub = _motherService
        .watchAccessRequestForDevice(vaultId: vaultId, deviceId: _deviceId)
        .listen((data) {
      if (!mounted || _user?.uid != user.uid) return;
      if (data != null) {
        _activation = data;
        _activationChecked = true;
        _refresh();
      } else {
        _legacyDeviceSub ??= _legacyDeviceRef
            .snapshots(includeMetadataChanges: true)
            .listen((doc) {
          if (!doc.exists && doc.metadata.isFromCache) return;
          _activation = doc.data();
          _activationChecked = true;
          _refresh();
        }, onError: _fail);
      }
    }, onError: _fail);
  }

  void _fail(Object error) {
    _ownerUid = null;
    _error = tr(
      'تعذر التحقق من التفعيل. تحقق من الإنترنت وقواعد الأمان.',
      'Could not verify activation. Check the connection and security rules.',
    );
    _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ActivationGate.isAdmin.value = _isOwner;
      if (!_allowed) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      _error = tr('تعذر تنفيذ العملية.', 'The operation failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() => _run(() async {
        final account = await GoogleSignIn().signIn();
        if (account == null) return;
        final auth = await account.authentication;
        await FirebaseAuth.instance.signInWithCredential(
          GoogleAuthProvider.credential(
            accessToken: auth.accessToken,
            idToken: auth.idToken,
          ),
        );
      });

  Future<void> _request() => _run(() async {
        final code = 100000 + Random.secure().nextInt(900000);
        await _motherService.submitAccessRequest(
          user: _user!,
          vaultId: _vaultId,
        );
        await _legacyDeviceRef.set(<String, dynamic>{
          'deviceId': _deviceId,
          'uid': _user!.uid,
          'email': _user!.email ?? '',
          'code': '$code',
          'status': 'pending',
          'requestedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      });

  Future<void> _signOut() => _run(() async {
        await GoogleSignIn().signOut();
        await FirebaseAuth.instance.signOut();
      });

  @override
  void dispose() {
    _authSub?.cancel();
    _ownerSub?.cancel();
    _accessReqSub?.cancel();
    _legacyDeviceSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed) {
      return KeyedSubtree(key: ValueKey(_user!.uid), child: widget.child);
    }

    final status = _activation?['status'];
    final String message;
    if (widget.firebaseInitError != null) {
      message = tr('Firebase غير مهيأ على هذا البناء.',
          'Firebase is not configured in this build.');
    } else if (_user == null) {
      message = tr('سجّل الدخول لتفعيل هذه النسخة.',
          'Sign in to activate this copy.');
    } else if (status == 'pending') {
      message = tr(
          'بانتظار موافقة الهاتف الأم لهذا الطلب.',
          'Waiting for mother device approval for this request.');
    } else if (status == 'revoked' || status == 'rejected') {
      message = tr('أوقف المالك تفعيل هذا الجهاز.',
          'The owner has revoked this device.');
    } else if (_ownerUid == null || !_activationChecked) {
      message = tr('جارٍ التحقق من التفعيل...', 'Checking activation...');
    } else {
      message = tr('هذا الجهاز غير مفعّل.', 'This device is not activated.');
    }

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Icon(Icons.lock_person, size: 56),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
              if (_error != null) Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              if (widget.firebaseInitError == null && _user == null)
                FilledButton(
                  onPressed: _busy ? null : _signIn,
                  child: Text(tr('الدخول بحساب Google', 'Sign in with Google')),
                ),
              if (_user != null) ...[
                if (_activationChecked && _activation == null)
                  FilledButton(
                    onPressed: _busy ? null : _request,
                    child: Text(tr('إرسال طلب التفعيل', 'Request activation')),
                  ),
                TextButton(
                  onPressed: _busy ? null : _signOut,
                  child: Text(tr('تبديل الحساب', 'Switch account')),
                ),
                SelectableText(
                  '${_user!.email}\nUID: ${_user!.uid}',
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ActivationAdminScreen extends StatelessWidget {
  const ActivationAdminScreen({super.key});

  Future<void> _setStatus(
    QueryDocumentSnapshot> doc,
    String status,
  ) async {
    final db = FirebaseFirestore.instance;
    final uid = doc.data()['uid'].toString();
    final all = await db
        .collection('device_activations')
        .where('uid', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));
    final active = all.docs.any((d) =>
        d.id == doc.id ? status == 'approved' : d.data()['status'] == 'approved');
    final batch = db.batch();
    batch.update(doc.reference, <String, dynamic>{
      'status': status,
      'reviewedAt': FieldValue.serverTimestamp(),
    });
    batch.set(db.collection('activated_users').doc(uid), <String, dynamic>{
      'active': active,
    });
    await batch.commit();
  }

  Future<void> _change(
    BuildContext context,
    QueryDocumentSnapshot> doc,
    String status,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(status == 'approved'
            ? tr('اعتماد هذا الجهاز من الهاتف الأم؟',
                'Approve this device from the mother phone?')
            : tr('إيقاف تفعيل هذا الجهاز؟', 'Revoke this device?')),
        content: Text(
          '${doc.data()['email'] ?? ''}\n${doc.data()['deviceId'] ?? ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('تأكيد', 'Confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _setStatus(doc, status);
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('تعذر تنفيذ العملية.', 'The operation failed.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('تفعيل الأجهزة', 'Device activations'))),
      body: StreamBuilder<QuerySnapshot>>(
        stream: FirebaseFirestore.instance
            .collection('device_activations')
            .orderBy('requestedAt', descending: true)
            .snapshots(),
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
                child: Text(tr('تعذر التحميل.', 'Could not load.')));
          }
          final docs = snap.data?.docs ?? [];
          return ListView(
            children: [
              for (final doc in docs)
                ListTile(
                  title: Text((doc.data()['email'] ?? '').toString()),
                  subtitle: Text(
                      '${doc.data()['deviceId']}\n${doc.data()['status']}'),
                  trailing: doc.data()['status'] == 'approved'
                      ? TextButton(
                          onPressed: () => _change(context, doc, 'revoked'),
                          child: Text(tr('إيقاف', 'Revoke')),
                        )
                      : FilledButton(
                          onPressed: () => _change(context, doc, 'approved'),
                          child: Text(tr('اعتماد', 'Approve')),
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}

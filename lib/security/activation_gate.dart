import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../app_settings.dart';
import '../services/mother_device_service.dart';
import 'update_checker.dart';

typedef JsonMap = Map<String, dynamic>;
typedef JsonSnapshot = DocumentSnapshot<JsonMap>;
typedef JsonList = List<JsonMap>;
typedef JsonQuery = QuerySnapshot<JsonMap>;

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
  final MotherDeviceService _service = MotherDeviceService();
  StreamSubscription<User?>? _authSub;
  StreamSubscription<JsonSnapshot>? _ownerSub;
  StreamSubscription<JsonSnapshot>? _deviceSub;
  StreamSubscription<JsonSnapshot>? _accountSub;
  StreamSubscription<JsonMap?>? _accessSub;
  StreamSubscription<MotherLockInfo>? _motherSub;
  StreamSubscription<JsonList>? _pendingSub;

  User? _user;
  String _deviceId = '';
  String? _ownerUid;
  MotherLockStatus _motherStatus = MotherLockStatus.inactive;
  JsonMap? _activation;
  JsonMap? _access;
  List<JsonMap> _pending = <JsonMap>[];
  bool _accountActive = false;
  bool _ownerChecked = false;
  bool _activationChecked = false;
  bool _accountChecked = false;
  bool _busy = false;
  bool _wasAllowed = false;
  bool _motherRegisteredAttempted = false;
  String? _error;
  int _generation = 0;

  String get _vaultId => 'acc_${_user!.uid}';

  bool get _isOwner => _user != null && _ownerUid == _user!.uid;

  bool get _isMotherHere => _motherStatus == MotherLockStatus.activeHere;

  bool get _canManageRequests => _isOwner || _isMotherHere;

  bool get _allowed {
    final user = _user;
    if (user == null) return false;
    if (_ownerUid == user.uid) return true;
    if (_activation?['status'] == 'revoked') return false;
    final accessStatus = _access?['status'];
    if (accessStatus == 'revoked' || accessStatus == 'rejected') return false;
    if (_accountChecked && !_accountActive) return false;

    final deviceApproved = _activation?['status'] == 'approved';
    final subApproved = accessStatus == 'approved';
    return _accountActive && (deviceApproved || subApproved);
  }

  bool get _canRequest {
    final user = _user;
    if (user == null || !_activationChecked) return false;
    if (_activation?['status'] == 'revoked') return false;
    final accessStatus = _access?['status'];
    if (accessStatus == 'pending' || accessStatus == 'approved') return false;
    if (_activation == null) return true;
    return accessStatus == null ||
        accessStatus == 'rejected' ||
        accessStatus == 'revoked';
  }

  DocumentReference<JsonMap> get _deviceRef => FirebaseFirestore.instance
      .collection('device_activations')
      .doc('${_deviceId}_${_user!.uid}');

  @override
  void initState() {
    super.initState();
    if (widget.firebaseInitError == null) {
      _authSub = FirebaseAuth.instance.authStateChanges().listen(_onUser);
    }
  }

  void _cancelUserStreams() {
    unawaited(_ownerSub?.cancel());
    unawaited(_deviceSub?.cancel());
    unawaited(_accountSub?.cancel());
    _ownerSub = null;
    _deviceSub = null;
    _accountSub = null;
    _cancelVaultStreams();
  }

  void _cancelVaultStreams() {
    unawaited(_accessSub?.cancel());
    unawaited(_motherSub?.cancel());
    unawaited(_pendingSub?.cancel());
    _accessSub = null;
    _motherSub = null;
    _pendingSub = null;
    _access = null;
    _pending = <JsonMap>[];
    _motherStatus = MotherLockStatus.inactive;
  }

  Future<void> _onUser(User? user) async {
    final generation = ++_generation;
    _cancelUserStreams();
    if (!mounted) return;
    _user = user;
    _ownerUid = null;
    _activation = null;
    _accountActive = false;
    _ownerChecked = false;
    _activationChecked = false;
    _accountChecked = false;
    _motherRegisteredAttempted = false;
    _wasAllowed = false;
    _error = null;
    _refresh();
    if (user == null) return;

    final deviceId = await _service.getOrCreateDeviceId();
    if (!mounted || generation != _generation) return;
    _deviceId = deviceId;
    final db = FirebaseFirestore.instance;

    _ownerSub = db
        .collection('app_config')
        .doc('owner')
        .snapshots(includeMetadataChanges: true)
        .listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      final uid = (doc.data()?['uid'] ?? '').toString();
      _ownerUid = uid.isEmpty ? null : uid;
      _ownerChecked = true;
      _error = null;
      _syncPendingStream();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'owner'));

    _deviceSub =
        _deviceRef.snapshots(includeMetadataChanges: true).listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      _activation = doc.data();
      _activationChecked = true;
      _error = null;
      _maybeRegisterMother();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'device'));

    _accountSub = db
        .collection('activated_users')
        .doc(user.uid)
        .snapshots(includeMetadataChanges: true)
        .listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      _accountActive = doc.data()?['active'] == true;
      _accountChecked = true;
      _error = null;
      _maybeRegisterMother();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'account'));

    _listenToVault();
  }

  void _maybeRegisterMother() {
    final user = _user;
    if (user == null || _motherRegisteredAttempted) return;
    if (_accountActive && _activation?['status'] == 'approved') {
      _motherRegisteredAttempted = true;
      unawaited(
        _service.ensureMotherRegistered(user: user, vaultId: _vaultId),
      );
    }
  }

  void _listenToVault() {
    if (_user == null || _deviceId.isEmpty) return;
    _cancelVaultStreams();
    final vaultId = _vaultId;

    _accessSub = _service
        .watchAccessRequestForDevice(vaultId: vaultId, deviceId: _deviceId)
        .listen((data) {
      _access = data;
      _refresh();
    }, onError: (Object _) {
      _access = null;
      _refresh();
    });

    _motherSub = _service.watchMotherLock(vaultId: vaultId).listen((info) {
      _motherStatus = info.status;
      _syncPendingStream();
      _refresh();
    }, onError: (Object _) {
      _motherStatus = MotherLockStatus.inactive;
      _syncPendingStream();
      _refresh();
    });
  }

  void _syncPendingStream() {
    if (_user == null || !_canManageRequests) {
      unawaited(_pendingSub?.cancel());
      _pendingSub = null;
      _pending = <JsonMap>[];
      return;
    }
    _pendingSub ??= _service
        .watchPendingAccessRequests(vaultId: _vaultId)
        .listen((requests) {
      _pending = requests;
      _refresh();
    }, onError: (Object _) {});
  }

  void _fail(Object error, {required String source}) {
    if (source == 'account') {
      _accountChecked = true;
      if (_activation?['status'] == 'approved' ||
          _access?['status'] == 'approved') {
        _refresh();
        return;
      }
    }
    if (source == 'device') {
      _activationChecked = true;
    }
    if (source == 'owner') {
      _ownerChecked = true;
    }
    _error = tr(
      'تعذر التحقق من التفعيل. تحقق من الإنترنت وقواعد الأمان.',
      'Could not verify activation. Check the connection and security rules.',
    );
    _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    final allowedNow = _allowed;
    final shouldPop = _wasAllowed && !allowedNow;
    _wasAllowed = allowedNow;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ActivationGate.isAdmin.value = _canManageRequests;
      if (shouldPop) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      } else if (allowedNow) {
        unawaited(AppUpdateChecker.checkForUpdate(context));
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
        _error = null;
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
        final user = _user;
        if (user == null) return;
        _error = null;
        final existingCode = (_activation?['code'] ?? '').toString().trim();
        final code = existingCode.isNotEmpty
            ? existingCode
            : '${100000 + Random.secure().nextInt(900000)}';

        await _deviceRef.set(<String, dynamic>{
          'deviceId': _deviceId,
          'uid': user.uid,
          'email': user.email ?? '',
          'code': code,
          'status': 'pending',
          'requestedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        await _service.submitAccessRequest(
          user: user,
          vaultId: _vaultId,
          code: code,
        );
      });

  Future<void> _review(String requestId, bool approve) => _run(() async {
        if (_user == null || !_canManageRequests) return;
        await _service.reviewAccessRequest(
          vaultId: _vaultId,
          requestId: requestId,
          approve: approve,
        );
      });

  Future<void> _signOut() => _run(() async {
        _cancelUserStreams();
        await GoogleSignIn().signOut();
        await FirebaseAuth.instance.signOut();
      });

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('تم نسخ رمز التفعيل.', 'Activation code copied.')),
      ),
    );
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_authSub?.cancel());
    _cancelUserStreams();
    super.dispose();
  }

  Widget _buildRequestCard() {
    final request = _pending.first;
    final requestId = (request['id'] ?? '').toString();
    final email = (request['requesterEmail'] ?? '').toString();
    final deviceId = (request['deviceId'] ?? '').toString();
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('طلب دخول من جهاز فرعي (${_pending.length})',
                  'Sub-device access request (${_pending.length})'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text('$email\n$deviceId', textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _review(requestId, false),
                  child: Text(tr('رفض', 'Reject')),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _review(requestId, true),
                  child: Text(tr('موافقة', 'Approve')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingCodeCard(String code) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('رمز التفعيل للمالك', 'Activation code for owner'),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 6),
            SelectableText(
              code,
              textDirection: TextDirection.ltr,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                letterSpacing: 4,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: () => unawaited(_copyCode(code)),
              icon: const Icon(Icons.copy, size: 18),
              label: Text(tr('نسخ الرمز', 'Copy code')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (_allowed && user != null) {
      return Stack(
        key: ValueKey(user.uid),
        children: [
          Positioned.fill(child: widget.child),
          if (_canManageRequests && _pending.isNotEmpty)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(child: _buildRequestCard()),
            ),
        ],
      );
    }

    final status = _activation?['status'];
    final accessStatus = _access?['status'];
    final isPending = status == 'pending' || accessStatus == 'pending';
    final pendingCode =
        ((_activation?['code'] ?? '').toString().trim().isNotEmpty
                ? _activation!['code']
                : (_access?['code'] ?? ''))
            .toString()
            .trim();

    final String message;
    if (widget.firebaseInitError != null) {
      message = tr('Firebase غير مهيأ على هذا البناء.',
          'Firebase is not configured in this build.');
    } else if (user == null) {
      message = tr('سجّل الدخول لتفعيل هذه النسخة.',
          'Sign in to activate this copy.');
    } else if (status == 'revoked') {
      message = tr('أوقف المالك تفعيل هذا الجهاز.',
          'The owner has revoked this device.');
    } else if (accessStatus == 'pending') {
      message = tr(
        'بانتظار موافقة الهاتف الأم فقط.',
        'Waiting for mother phone approval only.',
      );
    } else if (accessStatus == 'rejected') {
      message = tr('رفض الهاتف الأم طلب هذا الجهاز.',
          'The mother phone rejected this device.');
    } else if (status == 'pending') {
      message = tr(
        'بانتظار موافقة المالك. أرسل له الرمز الظاهر بالأسفل.',
        'Waiting for owner approval. Send them the code below.',
      );
    } else if (!_ownerChecked || !_activationChecked || !_accountChecked) {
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
              if (user != null && isPending && pendingCode.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildPendingCodeCard(pendingCode),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, textAlign: TextAlign.center),
              ],
              const SizedBox(height: 12),
              if (widget.firebaseInitError == null && user == null)
                FilledButton(
                  onPressed: _busy ? null : _signIn,
                  child: Text(tr('الدخول بحساب Google', 'Sign in with Google')),
                ),
              if (user != null) ...[
                if (_canRequest)
                  FilledButton(
                    onPressed: _busy ? null : _request,
                    child: Text(tr('إرسال طلب التفعيل', 'Request activation')),
                  ),
                TextButton(
                  onPressed: _busy ? null : _signOut,
                  child: Text(tr('تبديل الحساب', 'Switch account')),
                ),
                SelectableText(
                  '${user.email}\nUID: ${user.uid}',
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
    QueryDocumentSnapshot<JsonMap> doc,
    String status,
  ) async {
    final db = FirebaseFirestore.instance;
    final uid = (doc.data()['uid'] ?? '').toString();
    if (uid.isEmpty) return;

    final isRevoking = status == 'revoked';
    final allDevices = await db
        .collection('device_activations')
        .where('uid', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));

    final vaultRequests = await db
        .collection('account_vaults')
        .doc('acc_$uid')
        .collection('access_requests')
        .get();

    final batch = db.batch();

    if (isRevoking) {
      for (final d in allDevices.docs) {
        batch.update(d.reference, <String, dynamic>{
          'status': 'revoked',
          'reviewedAt': FieldValue.serverTimestamp(),
        });
      }

      batch.set(db.collection('activated_users').doc(uid), <String, dynamic>{
        'active': false,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      for (final req in vaultRequests.docs) {
        batch.update(req.reference, <String, dynamic>{
          'status': 'revoked',
          'reviewedAt': FieldValue.serverTimestamp(),
        });
      }
    } else if (status == 'approved') {
      final hasDocInQuery = allDevices.docs.any((d) => d.id == doc.id);
      if (!hasDocInQuery) {
        batch.update(doc.reference, <String, dynamic>{
          'status': 'approved',
          'reviewedAt': FieldValue.serverTimestamp(),
        });
      } else {
        for (final d in allDevices.docs) {
          batch.update(d.reference, <String, dynamic>{
            'status': 'approved',
            'reviewedAt': FieldValue.serverTimestamp(),
          });
        }
      }

      batch.set(db.collection('activated_users').doc(uid), <String, dynamic>{
        'active': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      for (final req in vaultRequests.docs) {
        if (req.data()['status'] == 'revoked') {
          batch.update(req.reference, <String, dynamic>{
            'status': 'approved',
            'reviewedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    } else {
      batch.update(doc.reference, <String, dynamic>{
        'status': status,
        'reviewedAt': FieldValue.serverTimestamp(),
      });
    }

    await batch.commit();
  }

  Future<void> _change(
    BuildContext context,
    QueryDocumentSnapshot<JsonMap> doc,
    String status,
  ) async {
    var typed = '';
    final expectedCode = (doc.data()['code'] ?? '').toString().trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(status == 'approved'
            ? tr('أدخل الرمز الذي أبلغك به المستخدم',
                'Enter the code the user gave you')
            : tr('إيقاف تفعيل هذا الجهاز؟', 'Revoke this device?')),
        content: status == 'approved' && expectedCode.isNotEmpty
            ? TextField(
                keyboardType: TextInputType.number,
                onChanged: (v) => typed = v.trim(),
              )
            : null,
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
    if (status == 'approved' &&
        expectedCode.isNotEmpty &&
        typed != expectedCode) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('الرمز غير مطابق.', 'The code does not match.'))));
      return;
    }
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
      body: StreamBuilder<JsonQuery>(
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
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      if (doc.data()['status'] != 'revoked')
                        TextButton(
                          onPressed: () => _change(context, doc, 'revoked'),
                          child: Text(tr('إيقاف', 'Revoke')),
                        ),
                      if (doc.data()['status'] != 'approved')
                        FilledButton(
                          onPressed: () => _change(context, doc, 'approved'),
                          child: Text(tr('اعتماد', 'Approve')),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../app_settings.dart';
import '../core/industry/industry_engine.dart';
import '../core/industry/industry_registry.dart';
import '../core/industry/industry_type.dart';
import '../services/mother_device_service.dart';
import 'update_checker.dart';

typedef JsonMap = Map<String, dynamic>;
typedef JsonSnapshot = DocumentSnapshot<JsonMap>;
typedef JsonList = List<JsonMap>;
typedef JsonQuery = QuerySnapshot<JsonMap>;

enum SubscriptionPlan {
  monthly('monthly', 30, 'شهري (30 يوم)', 'Monthly (30 days)'),
  halfYearly('half_yearly', 180, '6 أشهر (180 يوم)', '6 Months (180 days)'),
  yearly('yearly', 365, 'سنة (365 يوم)', 'Yearly (365 days)');

  final String id;
  final int days;
  final String labelAr;
  final String labelEn;

  const SubscriptionPlan(this.id, this.days, this.labelAr, this.labelEn);

  String get label => tr(labelAr, labelEn);

  static SubscriptionPlan fromId(String? raw) {
    for (final p in SubscriptionPlan.values) {
      if (p.id == raw) return p;
    }
    return SubscriptionPlan.monthly;
  }
}

class ActivationGate extends StatefulWidget {
  final String? firebaseInitError;
  final Widget child;

  const ActivationGate({
    super.key,
    required this.firebaseInitError,
    required this.child,
  });

  static final ValueNotifier<bool> isAdmin = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> isOwner = ValueNotifier<bool>(false);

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
  JsonMap? _accountDoc;
  JsonMap? _access;
  List<JsonMap> _pending = <JsonMap>[];
  bool _accountActive = false;
  bool _ownerChecked = false;
  bool _activationChecked = false;
  bool _accountChecked = false;
  bool _busy = false;
  bool _wasAllowed = false;
  bool _motherRegisteredAttempted = false;
  String? _localFallbackCode;
  String? _error;
  int _generation = 0;

  String get _vaultId => 'acc_${_user!.uid}';

  bool get _isOwner => _user != null && _ownerUid == _user!.uid;

  bool get _isMotherHere => _motherStatus == MotherLockStatus.activeHere;

  bool get _canManageRequests => _isOwner || _isMotherHere;

  DateTime? _parseExpiry(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  bool get _isSubscriptionExpired {
    final now = DateTime.now();
    final accExp = _parseExpiry(_accountDoc?['expiresAt']);
    if (accExp != null && !accExp.isAfter(now)) return true;
    final devExp = _parseExpiry(_activation?['expiresAt']);
    if (devExp != null && accExp == null && !devExp.isAfter(now)) return true;
    return false;
  }

  bool get _allowed {
    final user = _user;
    if (user == null) return false;
    if (_ownerUid == user.uid) return true;
    if (_isSubscriptionExpired) return false;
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
    final accessStatus = _access?['status'];
    if (accessStatus == 'pending') return false;
    final status = _activation?['status'];
    if (status == 'revoked' || _isSubscriptionExpired) return true;
    if (status == 'approved' && _accountActive) return false;
    if (accessStatus == 'approved' && _accountActive) return false;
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

  void _syncIndustrySession() {
    final user = _user;
    if (user == null) return;
    final isOwner = _isOwner;

    final industryCode = (_activation?['industryType'] ??
            _access?['industryType'] ??
            _accountDoc?['industryType'] ??
            IndustryType.general.code)
        .toString();
    final branchId = (_activation?['branchId'] ??
            _access?['branchId'] ??
            _accountDoc?['branchId'] ??
            (isOwner ? 'main_branch' : 'branch_${user.uid}'))
        .toString();
    final branchName = (_activation?['branchName'] ??
            _access?['branchName'] ??
            _accountDoc?['branchName'] ??
            (isOwner ? 'المخزن الرئيسي' : 'فرع مخصص'))
        .toString();

    IndustrySessionController.instance.bindActivatedDevice(
      branchId: branchId,
      branchName: branchName,
      industryType: IndustryType.fromCode(industryCode),
      isOwner: isOwner,
      deviceId: _deviceId.isNotEmpty ? _deviceId : null,
    );
  }

  Future<void> _onUser(User? user) async {
    final generation = ++_generation;
    _cancelUserStreams();
    if (!mounted) return;
    _user = user;
    _ownerUid = null;
    _activation = null;
    _accountDoc = null;
    _accountActive = false;
    _ownerChecked = false;
    _activationChecked = false;
    _accountChecked = false;
    _motherRegisteredAttempted = false;
    _localFallbackCode = null;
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
      _syncIndustrySession();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'owner'));

    _deviceSub =
        _deviceRef.snapshots(includeMetadataChanges: true).listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      _activation = doc.data();
      _activationChecked = true;
      final code = (_activation?['code'] ?? '').toString().trim();
      if (code.isNotEmpty) {
        _localFallbackCode = code;
      } else if (_activation?['status'] == 'revoked' &&
          _localFallbackCode == null) {
        _localFallbackCode = '${100000 + Random.secure().nextInt(900000)}';
      }
      _error = null;
      _maybeRegisterMother();
      _syncIndustrySession();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'device'));

    _accountSub = db
        .collection('activated_users')
        .doc(user.uid)
        .snapshots(includeMetadataChanges: true)
        .listen((doc) {
      if (!doc.exists && doc.metadata.isFromCache) return;
      _accountDoc = doc.data();
      _accountActive = _accountDoc?['active'] == true;
      _accountChecked = true;
      _error = null;
      _maybeRegisterMother();
      _syncIndustrySession();
      _refresh();
    }, onError: (Object error) => _fail(error, source: 'account'));

    _listenToVault();
  }

  void _maybeRegisterMother() {
    final user = _user;
    if (user == null || _motherRegisteredAttempted) return;
    if (_accountActive &&
        !_isSubscriptionExpired &&
        _activation?['status'] == 'approved') {
      _motherRegisteredAttempted = true;
      final industry = IndustryType.fromCode(
        (_activation?['industryType'] ?? _accountDoc?['industryType'])
            ?.toString(),
      );
      unawaited(
        _service.ensureMotherRegistered(
          user: user,
          vaultId: _vaultId,
          industryType: industry,
        ),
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
      _syncIndustrySession();
      _refresh();
    }, onError: (Object _) {
      _access = null;
      _refresh();
    });

    _motherSub = _service.watchMotherLock(vaultId: vaultId).listen((info) {
      _motherStatus = info.status;
      _syncPendingStream();
      _syncIndustrySession();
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
      ActivationGate.isOwner.value = _isOwner;
      ActivationGate.isAdmin.value = _isOwner;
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
        final fromDoc = (_activation?['code'] ?? '').toString().trim();
        final code = fromDoc.isNotEmpty
            ? fromDoc
            : ((_localFallbackCode ?? '').trim().isNotEmpty
                ? _localFallbackCode!.trim()
                : '${100000 + Random.secure().nextInt(900000)}');
        _localFallbackCode = code;

        final currentIndustry = IndustrySessionController.instance.activeType;

        await _deviceRef.set(<String, dynamic>{
          'deviceId': _deviceId,
          'uid': user.uid,
          'email': user.email ?? '',
          'code': code,
          'industryType': currentIndustry.code,
          'status': 'pending',
          'requestedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        await _service.submitAccessRequest(
          user: user,
          vaultId: _vaultId,
          code: code,
          industryType: currentIndustry,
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
        ActivationGate.isOwner.value = false;
        ActivationGate.isAdmin.value = false;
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
    final industry =
        IndustryType.fromCode(request['industryType']?.toString());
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
            Text('$email\n$deviceId\n${industry.labelAr}',
                textAlign: TextAlign.center),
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
    final rawCode = (_activation?['code'] ?? '').toString().trim().isNotEmpty
        ? _activation!['code']
        : ((_access?['code'] ?? '').toString().trim().isNotEmpty
            ? _access!['code']
            : (_localFallbackCode ?? ''));
    final pendingCode = rawCode.toString().trim();

    final showCodeCard = user != null &&
        (isPending || status == 'revoked' || _isSubscriptionExpired) &&
        pendingCode.isNotEmpty;

    final String message;
    if (widget.firebaseInitError != null) {
      message = tr('Firebase غير مهيأ على هذا البناء.',
          'Firebase is not configured in this build.');
    } else if (user == null) {
      message = tr('سجّل الدخول لتفعيل هذه النسخة.',
          'Sign in to activate this copy.');
    } else if (_isSubscriptionExpired) {
      message = tr(
        'انتهت فترة التفعيل لهذا الحساب. أرسل الرمز للمالك للتجديد.',
        'Subscription expired. Send the code below to the owner to renew.',
      );
    } else if (status == 'revoked') {
      message = tr(
        'أوقف المالك تفعيل هذا الجهاز. يمكنك طلب إعادة التفعيل بالرمز أدناه.',
        'The owner revoked this device. Request reactivation with the code below.',
      );
    } else if (accessStatus == 'pending' &&
        _motherStatus != MotherLockStatus.inactive) {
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
              if (showCodeCard) ...[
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
                    child: Text(
                      status == 'revoked' || _isSubscriptionExpired
                          ? tr('طلب إعادة التفعيل', 'Request reactivation')
                          : tr('إرسال طلب التفعيل', 'Request activation'),
                    ),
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

class _AccountGroup {
  final String uid;
  final String email;
  final List<QueryDocumentSnapshot<JsonMap>> docs;

  _AccountGroup({
    required this.uid,
    required this.email,
    required this.docs,
  });

  String get status {
    if (docs.any((d) => d.data()['status'] == 'pending')) return 'pending';
    if (docs.any((d) => d.data()['status'] == 'approved')) return 'approved';
    if (docs.any((d) => d.data()['status'] == 'revoked')) return 'revoked';
    return (docs.first.data()['status'] ?? 'pending').toString();
  }

  String get code {
    for (final d in docs) {
      final c = (d.data()['code'] ?? '').toString().trim();
      if (c.isNotEmpty) return c;
    }
    return '';
  }

  IndustryType get industryType {
    for (final d in docs) {
      final raw = d.data()['industryType']?.toString().trim();
      if (raw != null && raw.isNotEmpty) {
        return IndustryType.fromCode(raw);
      }
    }
    return IndustryType.general;
  }

  String get branchName {
    for (final d in docs) {
      final b = (d.data()['branchName'] ?? '').toString().trim();
      if (b.isNotEmpty) return b;
    }
    return 'المخزن الرئيسي';
  }

  DateTime? get expiresAt {
    DateTime? latest;
    for (final d in docs) {
      final raw = d.data()['expiresAt'];
      if (raw is Timestamp) {
        final dt = raw.toDate();
        if (latest == null || dt.isAfter(latest)) latest = dt;
      }
    }
    return latest;
  }

  String get planId {
    for (final d in docs) {
      final p = (d.data()['plan'] ?? '').toString().trim();
      if (p.isNotEmpty) return p;
    }
    return SubscriptionPlan.monthly.id;
  }
}

class _ApprovalChoice {
  final SubscriptionPlan plan;
  final IndustryType industry;
  final String branchName;

  const _ApprovalChoice({
    required this.plan,
    required this.industry,
    required this.branchName,
  });
}

class ActivationAdminScreen extends StatelessWidget {
  const ActivationAdminScreen({super.key});

  Future<void> _applyAccountStatus({
    required String uid,
    required String status,
    SubscriptionPlan? plan,
    DateTime? expiresAt,
    IndustryType? industryType,
    String? branchName,
    List<QueryDocumentSnapshot<JsonMap>>? fallbackDocs,
  }) async {
    final db = FirebaseFirestore.instance;
    if (uid.isEmpty) return;

    final allDevices = await db
        .collection('device_activations')
        .where('uid', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));

    final targets = allDevices.docs.isNotEmpty
        ? allDevices.docs
        : (fallbackDocs ?? const <QueryDocumentSnapshot<JsonMap>>[]);

    final vaultRequests = await db
        .collection('account_vaults')
        .doc('acc_$uid')
        .collection('access_requests')
        .get();

    final batch = db.batch();
    final isRevoking = status == 'revoked';
    final isApproving = status == 'approved';

    final expiryTs = expiresAt != null ? Timestamp.fromDate(expiresAt) : null;

    for (final d in targets) {
      final payload = <String, dynamic>{
        'status': status,
        'reviewedAt': FieldValue.serverTimestamp(),
      };
      if (industryType != null) {
        payload['industryType'] = industryType.code;
      }
      if (branchName != null && branchName.trim().isNotEmpty) {
        payload['branchName'] = branchName.trim();
      }
      if (isApproving && plan != null && expiryTs != null) {
        payload['plan'] = plan.id;
        payload['expiresAt'] = expiryTs;
      }
      batch.update(d.reference, payload);
    }

    if (isRevoking) {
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
    } else if (isApproving) {
      final userPayload = <String, dynamic>{
        'active': true,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (industryType != null) {
        userPayload['industryType'] = industryType.code;
      }
      if (branchName != null && branchName.trim().isNotEmpty) {
        userPayload['branchName'] = branchName.trim();
      }
      if (plan != null && expiryTs != null) {
        userPayload['plan'] = plan.id;
        userPayload['expiresAt'] = expiryTs;
      }
      batch.set(
        db.collection('activated_users').doc(uid),
        userPayload,
        SetOptions(merge: true),
      );

      for (final req in vaultRequests.docs) {
        final reqPayload = <String, dynamic>{
          'reviewedAt': FieldValue.serverTimestamp(),
        };
        if (industryType != null) {
          reqPayload['industryType'] = industryType.code;
        }
        if (branchName != null && branchName.trim().isNotEmpty) {
          reqPayload['branchName'] = branchName.trim();
        }
        if (req.data()['status'] == 'revoked' ||
            req.data()['status'] == 'pending') {
          reqPayload['status'] = 'approved';
        }
        batch.update(req.reference, reqPayload);
      }
    } else {
      batch.set(db.collection('activated_users').doc(uid), <String, dynamic>{
        'active': false,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    await batch.commit();
  }

  Future<_ApprovalChoice?> _pickPlanDialog(
    BuildContext context, {
    required String title,
    required SubscriptionPlan initialPlan,
    required IndustryType initialIndustry,
    required String initialBranchName,
    required String expectedCode,
    required bool requireCode,
  }) async {
    var selectedPlan = initialPlan;
    var selectedIndustry = initialIndustry;
    final branchController = TextEditingController(text: initialBranchName);
    var typedCode = '';

    final result = await showDialog<_ApprovalChoice>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<IndustryType>(
                  value: selectedIndustry,
                  decoration: InputDecoration(
                    labelText: tr('تخصيص المهنة للجهاز', 'Device industry'),
                  ),
                  items: [
                    for (final type in IndustryType.values)
                      DropdownMenuItem(
                        value: type,
                        child: Text(type.labelAr),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() => selectedIndustry = v);
                    }
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: branchController,
                  decoration: InputDecoration(
                    labelText: tr('اسم الفرع / المخزن', 'Branch / Store name'),
                  ),
                ),
                const SizedBox(height: 10),
                for (final plan in SubscriptionPlan.values)
                  RadioListTile<SubscriptionPlan>(
                    contentPadding: EdgeInsets.zero,
                    title: Text(plan.label),
                    value: plan,
                    groupValue: selectedPlan,
                    onChanged: (v) {
                      if (v != null) setDialogState(() => selectedPlan = v);
                    },
                  ),
                if (requireCode && expectedCode.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  TextField(
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: tr('أدخل الرمز الذي أبلغك به المستخدم',
                          'Enter the code the user gave you'),
                    ),
                    onChanged: (v) => typedCode = v.trim(),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (requireCode &&
                    expectedCode.isNotEmpty &&
                    typedCode != expectedCode) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                          tr('الرمز غير مطابق.', 'The code does not match.')),
                    ),
                  );
                  return;
                }
                final branch = branchController.text.trim().isEmpty
                    ? IndustryRegistry.of(selectedIndustry).titleAr
                    : branchController.text.trim();
                Navigator.pop(
                  ctx,
                  _ApprovalChoice(
                    plan: selectedPlan,
                    industry: selectedIndustry,
                    branchName: branch,
                  ),
                );
              },
              child: Text(tr('تأكيد', 'Confirm')),
            ),
          ],
        ),
      ),
    );
    branchController.dispose();
    return result;
  }

  Future<void> _approveGroup(
    BuildContext context,
    _AccountGroup group,
  ) async {
    final choice = await _pickPlanDialog(
      context,
      title: tr('اعتماد الحساب وتحديد المهنة والمدة',
          'Approve account, industry & plan'),
      initialPlan: SubscriptionPlan.fromId(group.planId),
      initialIndustry: group.industryType,
      initialBranchName: group.branchName,
      expectedCode: group.code,
      requireCode: true,
    );
    if (choice == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final expiresAt = DateTime.now().add(Duration(days: choice.plan.days));
      await _applyAccountStatus(
        uid: group.uid,
        status: 'approved',
        plan: choice.plan,
        expiresAt: expiresAt,
        industryType: choice.industry,
        branchName: choice.branchName,
        fallbackDocs: group.docs,
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'تم اعتماد الحساب (${choice.industry.labelAr} - ${choice.plan.label}).',
              'Account approved (${choice.industry.labelAr} - ${choice.plan.label}).',
            ),
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('تعذر تنفيذ العملية.', 'The operation failed.'))));
    }
  }

  Future<void> _editGroup(
    BuildContext context,
    _AccountGroup group,
  ) async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('تعديل اشتراك ومهنة الحساب',
            'Edit account subscription & industry')),
        content: Text(group.email),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'revoke'),
            child: Text(tr('إيقاف الاشتراك', 'Revoke')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'renew'),
            child: Text(tr('تجديد / تغيير المهنة', 'Renew / Change industry')),
          ),
        ],
      ),
    );
    if (action == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      if (action == 'revoke') {
        await _applyAccountStatus(
          uid: group.uid,
          status: 'revoked',
          fallbackDocs: group.docs,
        );
        messenger.showSnackBar(
          SnackBar(content: Text(tr('تم إيقاف الحساب.', 'Account revoked.'))),
        );
        return;
      }

      final choice = await _pickPlanDialog(
        context,
        title: tr('اختر المهنة ومدة التجديد', 'Choose industry & renewal plan'),
        initialPlan: SubscriptionPlan.fromId(group.planId),
        initialIndustry: group.industryType,
        initialBranchName: group.branchName,
        expectedCode: group.code,
        requireCode: false,
      );
      if (choice == null || !context.mounted) return;
      final base =
          (group.expiresAt != null && group.expiresAt!.isAfter(DateTime.now()))
              ? group.expiresAt!
              : DateTime.now();
      final expiresAt = base.add(Duration(days: choice.plan.days));
      await _applyAccountStatus(
        uid: group.uid,
        status: 'approved',
        plan: choice.plan,
        expiresAt: expiresAt,
        industryType: choice.industry,
        branchName: choice.branchName,
        fallbackDocs: group.docs,
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
              tr('تم تحديث المهنة وفترة التفعيل.', 'Industry & plan updated.')),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('تعذر تنفيذ العملية.', 'The operation failed.'))));
    }
  }

  Future<void> _deleteGroup(
    BuildContext context,
    _AccountGroup group,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('حذف الحساب وجميع أجهزته؟',
            'Delete account & all its devices?')),
        content: Text(
          tr(
            'سيتم حذف سجلات التفعيل وطلبات الدخول لهذا الحساب.',
            'Activation records and access requests for this account will be deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('حذف', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();

      for (final d in group.docs) {
        batch.delete(d.reference);
      }
      if (group.uid.isNotEmpty) {
        batch.delete(db.collection('activated_users').doc(group.uid));
        final reqs = await db
            .collection('account_vaults')
            .doc('acc_${group.uid}')
            .collection('access_requests')
            .get();
        for (final r in reqs.docs) {
          batch.delete(r.reference);
        }
      }
      await batch.commit();
      messenger.showSnackBar(
        SnackBar(content: Text(tr('تم حذف الحساب.', 'Account deleted.'))),
      );
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('تعذر تنفيذ الحذف.', 'Delete failed.'))));
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return tr('غير محدد', 'Not set');
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr('تفعيل الأجهزة', 'Device activations'))),
        body: Center(
          child: Text(tr('سجّل الدخول أولاً.', 'Sign in first.')),
        ),
      );
    }

    return ValueListenableBuilder<bool>(
      valueListenable: ActivationGate.isOwner,
      builder: (context, isOwner, _) {
        final Query<JsonMap> query = isOwner
            ? FirebaseFirestore.instance
                .collection('device_activations')
                .orderBy('requestedAt', descending: true)
            : FirebaseFirestore.instance
                .collection('device_activations')
                .where('uid', isEqualTo: user.uid);

        return Scaffold(
          appBar:
              AppBar(title: Text(tr('تفعيل الأجهزة', 'Device activations'))),
          body: StreamBuilder<JsonQuery>(
            stream: query.snapshots(),
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(
                  child: Text(tr('تعذر التحميل.', 'Could not load.')),
                );
              }
              final docs = snap.data?.docs ?? [];
              final grouped = <String, _AccountGroup>{};
              for (final doc in docs) {
                final data = doc.data();
                final uid = (data['uid'] ?? '').toString().trim();
                final email = (data['email'] ?? '').toString().trim();
                final key = uid.isNotEmpty
                    ? uid
                    : (email.isNotEmpty ? email : doc.id);
                final existing = grouped[key];
                if (existing == null) {
                  grouped[key] = _AccountGroup(
                    uid: uid,
                    email: email.isNotEmpty ? email : uid,
                    docs: [doc],
                  );
                } else {
                  existing.docs.add(doc);
                }
              }

              final groups = grouped.values.toList();
              return ListView.separated(
                itemCount: groups.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final g = groups[index];
                  final status = g.status;
                  final exp = g.expiresAt;
                  final expired = exp != null && !exp.isAfter(DateTime.now());
                  final plan = SubscriptionPlan.fromId(g.planId);

                  return ListTile(
                    title: Text(g.email),
                    subtitle: Text(
                      '${tr("الحالة", "Status")}: $status'
                      '${expired ? " (${tr("منتهي", "Expired")})" : ""}\n'
                      '${tr("المهنة", "Industry")}: ${g.industryType.labelAr} | '
                      '${tr("الفرع", "Branch")}: ${g.branchName}\n'
                      '${tr("الأجهزة", "Devices")}: ${g.docs.length} | '
                      '${tr("الباقة", "Plan")}: ${plan.label}\n'
                      '${tr("الانتهاء", "Expires")}: ${_formatDate(exp)}'
                      '${g.code.isNotEmpty ? " | ${tr("الرمز", "Code")}: ${g.code}" : ""}',
                    ),
                    isThreeLine: true,
                    trailing: isOwner
                        ? Wrap(
                            spacing: 4,
                            children: [
                              if (status != 'approved' || expired)
                                FilledButton(
                                  onPressed: () => _approveGroup(context, g),
                                  child: Text(tr('اعتماد', 'Approve')),
                                ),
                              IconButton(
                                tooltip: tr('تعديل', 'Edit'),
                                onPressed: () => _editGroup(context, g),
                                icon: const Icon(Icons.edit),
                              ),
                              IconButton(
                                tooltip: tr('حذف', 'Delete'),
                                onPressed: () => _deleteGroup(context, g),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          )
                        : null,
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}

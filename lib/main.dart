import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:team_app/models/erp_models.dart';

import 'services/mother_device_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String? firebaseError;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    firebaseError = e.toString();
  }
  runApp(TeamApp(firebaseInitError: firebaseError));
}

class TeamApp extends StatelessWidget {
  final String? firebaseInitError;
  const TeamApp({super.key, this.firebaseInitError});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'تيم',
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('ar', 'SY')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1B5E20),
        scaffoldBackgroundColor: const Color(0xFFF4F6F8),
      ),
      home: TeamHomeScreen(firebaseInitError: firebaseInitError),
    );
  }
}

class WarehouseStore {
  final String id;
  String name;
  String branch;
  BusinessVertical vertical;
  String phone;
  String address;
  String invoiceFooterNote;
  final List<ProductItem> items;

  WarehouseStore({
    required this.id,
    required this.name,
    required this.branch,
    this.vertical = BusinessVertical.general,
    this.phone = '',
    this.address = '',
    this.invoiceFooterNote = 'شكراً لتعاملكم معنا',
    required this.items,
  });

  BusinessTemplate get template => BusinessTemplate.forVertical(vertical);

  WarehouseProfile toProfile() => WarehouseProfile(
        id: id,
        name: name,
        branchName: branch,
        vertical: vertical,
        phone: phone,
        address: address,
        invoiceFooterNote: invoiceFooterNote,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'branch': branch,
        'vertical': vertical.id,
        'phone': phone,
        'address': address,
        'invoiceFooterNote': invoiceFooterNote,
        'items': items.map((p) {
          final m = p.toMap();
          m['qty'] = p.quantity.round();
          m['priceNewSyp'] = p.sellPrice;
          m['imagePath'] = p.imageUrl;
          return m;
        }).toList(),
      };

  static WarehouseStore fromMap(Map<String, dynamic> wMap) {
    final wId = (wMap['id'] ?? 'w').toString();
    final rawItems = (wMap['items'] as List<dynamic>? ?? []);
    return WarehouseStore(
      id: wId,
      name: (wMap['name'] ?? 'المخزن الرئيسي').toString(),
      branch: (wMap['branch'] ?? 'الفرع الرئيسي').toString(),
      vertical: BusinessVertical.fromId(wMap['vertical']?.toString()),
      phone: (wMap['phone'] ?? '').toString(),
      address: (wMap['address'] ?? '').toString(),
      invoiceFooterNote:
          (wMap['invoiceFooterNote'] ?? 'شكراً لتعاملكم معنا').toString(),
      items: rawItems.whereType<Map>().map((i) {
        final itemMap = Map<String, dynamic>.from(i);
        if (itemMap['sellPrice'] == null && itemMap['priceNewSyp'] != null) {
          itemMap['sellPrice'] = itemMap['priceNewSyp'];
        }
        if (itemMap['quantity'] == null && itemMap['qty'] != null) {
          itemMap['quantity'] = itemMap['qty'];
        }
        if (itemMap['imageUrl'] == null && itemMap['imagePath'] != null) {
          itemMap['imageUrl'] = itemMap['imagePath'];
        }
        return ProductItem.fromMap(itemMap, defaultWarehouseId: wId);
      }).toList(),
    );
  }
}

class TeamHomeScreen extends StatefulWidget {
  final String? firebaseInitError;
  const TeamHomeScreen({super.key, this.firebaseInitError});

  @override
  State<TeamHomeScreen> createState() => _TeamHomeScreenState();
}

class _TeamHomeScreenState extends State<TeamHomeScreen> {
  final ImagePicker _picker = ImagePicker();
  final GoogleSignIn _googleSignIn = GoogleSignIn();

  int _selectedTab = 0;
  int _reportPeriodIndex = 0;
  bool showInNewSyp = true;
  late final MotherDeviceService _motherService;
  StreamSubscription<MotherLockInfo>? _motherSub;
  MotherLockInfo? _motherInfo;
  String? _motherError;
  bool isLoading = false;
  double usdToNewSypRate = 141.5;
  String rateSource = 'sp-today.com';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  User? _currentUser;
  String? _accountDocId;
  Object? _teamSub;
  Object? _authSub;

  late final TextEditingController _branchCtrl;
  String syncStatus = 'محلي (بياناتك محفوظة على الجهاز وتصمد بعد التحديث)';

  final List<WarehouseStore> warehouses = [
    WarehouseStore(
      id: 'w1',
      name: 'المخزن الرئيسي',
      branch: 'الفرع الرئيسي',
      vertical: BusinessVertical.general,
      items: [],
    ),
  ];
  int activeWarehouseIndex = 0;

  final List<InvoiceRecord> invoices = [];
  final List<StockMovement> movements = [];
  final List<InvoiceLine> _cartLines = [];
  int _nextInvoiceNumber = 1001;

  WarehouseStore get currentWarehouse => warehouses[activeWarehouseIndex];

  void _cancelSub(Object? sub) {
    if (sub == null) return;
    try {
      (sub as dynamic).cancel();
    } catch (_) {}
  }

  String _storageKeyForUser(User? user) {
    if (user == null) return 'guest_local';
    return 'acc_${user.uid}';
  }

  File _localStoreFile(String scopeKey) {
    final safeKey = scopeKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    // يستخدم مساراً ثابتاً داخل مجلد بيانات التطبيق المعزول في Android
    // ولا يُحذف عند التحديث فوق النسخة القديمة (update).
    return File('/data/data/com.team.app/files/taim_store_$safeKey.json');
  }

  Future<void> _saveLocalSnapshot({User? user}) async {
    final targetUser = user ?? _currentUser;
    final scopeKey = _storageKeyForUser(targetUser);
    try {
      final file = _localStoreFile(scopeKey);
      await file.parent.create(recursive: true);
      final payload = {
        'branch': _branchCtrl.text,
        'activeWarehouseIndex': activeWarehouseIndex,
        'nextInvoiceNumber': _nextInvoiceNumber,
        'warehouses': warehouses.map((w) => w.toMap()).toList(),
        'invoices': invoices.take(300).map((e) => e.toMap()).toList(),
        'movements': movements.take(600).map((e) => e.toMap()).toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  Future<void> _loadLocalSnapshot({required User? user}) async {
    final scopeKey = _storageKeyForUser(user);
    try {
      final file = _localStoreFile(scopeKey);
      if (!await file.exists()) {
        if (!mounted) return;
        setState(() {
          warehouses
            ..clear()
            ..add(
              WarehouseStore(
                id: 'w1',
                name: 'المخزن الرئيسي',
                branch: _branchCtrl.text.isEmpty ? 'الفرع الرئيسي' : _branchCtrl.text,
                vertical: BusinessVertical.general,
                items: [],
              ),
            );
          activeWarehouseIndex = 0;
          invoices.clear();
          movements.clear();
          _cartLines.clear();
          _nextInvoiceNumber = 1001;
        });
        return;
      }

      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return;
      final data = Map<String, dynamic>.from(raw);
      _applyStatePayload(data);
    } catch (_) {}
  }

  void _applyStatePayload(Map<String, dynamic> data) {
    if (!mounted) return;
    final rawWarehouses = data['warehouses'] as List<dynamic>?;
    final rawInvoices = data['invoices'] as List<dynamic>?;
    final rawMovements = data['movements'] as List<dynamic>?;
    final branch = data['branch']?.toString();

    setState(() {
      if (branch != null && branch.isNotEmpty) {
        _branchCtrl.text = branch;
      }
      if (rawWarehouses != null && rawWarehouses.isNotEmpty) {
        final parsed = rawWarehouses
            .whereType<Map>()
            .map((entry) => WarehouseStore.fromMap(Map<String, dynamic>.from(entry)))
            .toList();
        if (parsed.isNotEmpty) {
          warehouses
            ..clear()
            ..addAll(parsed);
          activeWarehouseIndex =
              (data['activeWarehouseIndex'] as int? ?? 0).clamp(0, warehouses.length - 1);
        }
      } else {
        warehouses
          ..clear()
          ..add(
            WarehouseStore(
              id: 'w1',
              name: 'المخزن الرئيسي',
              branch: _branchCtrl.text.isEmpty ? 'الفرع الرئيسي' : _branchCtrl.text,
              vertical: BusinessVertical.general,
              items: [],
            ),
          );
        activeWarehouseIndex = 0;
      }

      invoices.clear();
      if (rawInvoices != null) {
        invoices.addAll(
          rawInvoices.map(_safeInvoiceFromMap).whereType<InvoiceRecord>(),
        );
      }

      movements.clear();
      if (rawMovements != null) {
        movements.addAll(
          rawMovements.map(_safeMovementFromMap).whereType<StockMovement>(),
        );
      }

      final maxNum = invoices.fold<int>(
        1000,
        (prev, inv) => inv.invoiceNumber > prev ? inv.invoiceNumber : prev,
      );
      _nextInvoiceNumber = (data['nextInvoiceNumber'] as int?) ?? (maxNum + 1);
      if (_nextInvoiceNumber <= maxNum) _nextInvoiceNumber = maxNum + 1;
    });
  }

  @override
  void initState() {
    super.initState();
    _branchCtrl = TextEditingController(text: 'دمشق - المركز');
    _loadLocalSnapshot(user: null);

    if (widget.firebaseInitError != null) {
      syncStatus = 'وضع محلي فقط (محفوظ على الجهاز ضد التحديثات)';
    } else {
      _motherService = MotherDeviceService();
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) async {
        if (!mounted) return;
        setState(() => _currentUser = user);
        _cancelSub(_teamSub);
        _teamSub = null;
        _watchMotherLock(user);

        if (user != null) {
          await _loadLocalSnapshot(user: user);
          await _loadAccountVaultAndSubscribe(user);
        } else {
          await _loadLocalSnapshot(user: null);
          if (!mounted) return;
          setState(() {
            _accountDocId = null;
            syncStatus = 'وضع محلي غير مربوط — بياناتك محفوظة عند التحديث';
          });
        }
      });
    }

    _fetchExchangeRateFromSpTodayOnly();
    _rateTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _fetchExchangeRateFromSpTodayOnly(),
    );
  }

  @override
  void dispose() {
    _cancelSub(_authSub);
    _cancelSub(_teamSub);
    _motherSub?.cancel();
    _rateTimer?.cancel();
    _branchCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _watchMotherLock(User? user) {
    _motherSub?.cancel();
    _motherSub = null;
    if (!mounted) return;
    setState(() {
      _motherInfo = null;
      _motherError = null;
    });
    if (user == null) return;

    _motherSub = _motherService
        .watchMotherLock(vaultId: 'acc_${user.uid}')
        .listen(
      (info) {
        if (!mounted) return;
        setState(() {
          _motherInfo = info;
          _motherError = null;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _motherInfo = null;
          _motherError = _motherErrorText(error);
        });
      },
    );
  }

  String _motherErrorText(Object error) {
    if (error is MotherLockException) return error.toString();
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return 'لا تملك صلاحية تنفيذ هذه العملية.';
      }
      if (error.code == 'unavailable') {
        return 'تعذر الاتصال بالخادم. تحقق من الإنترنت ثم أعد المحاولة.';
      }
    }
    return 'تعذر تنفيذ العملية. تحقق من الاتصال ثم أعد المحاولة.';
  }

  Future<void> _runMotherAction(Future<String> Function() action) async {
    if (isLoading) return;
    setState(() => isLoading = true);
    try {
      _showSnack(await action());
    } catch (e) {
      _showSnack(_motherErrorText(e));
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _toggleMotherLock(bool enable) async {
    final user = _currentUser;
    if (user == null) return;
    await _runMotherAction(
      () => _motherService.toggleLock(
        user: user,
        vaultId: 'acc_${user.uid}',
        enable: enable,
      ),
    );
  }

  Future<void> _confirmForceUnlock() async {
    final user = _currentUser;
    if (user == null || isLoading) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد فك القفل الإداري'),
        content: const Text(
          'سيتم إلغاء قفل الهاتف الأم المسجّل على جهاز آخر. استخدم هذا الخيار فقط عند فقدان الجهاز الأم أو تعطله. هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، فك القفل'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _currentUser?.uid != user.uid) return;
    await _runMotherAction(
      () => _motherService.forceUnlock(user: user, vaultId: 'acc_${user.uid}'),
    );
  }

  Widget _buildMotherDeviceCard() {
    final user = _currentUser;
    final info = _motherInfo;
    final status = info?.status;

    final IconData icon;
    final Color color;
    final String title;
    final String buttonLabel;
    VoidCallback? onPressed;

    if (user == null) {
      icon = Icons.phonelink_off;
      color = Colors.grey;
      title = 'اربط حساب غوغل لإدارة الهاتف الأم';
      buttonLabel = 'تفعيل الهاتف الأم';
    } else if (_motherError != null) {
      icon = Icons.error_outline;
      color = Colors.red.shade700;
      title = _motherError!;
      buttonLabel = 'إعادة المحاولة';
      onPressed = () => _watchMotherLock(user);
    } else if (status == null) {
      icon = Icons.hourglass_empty;
      color = Colors.grey;
      title = 'جارٍ التحقق من حالة الهاتف الأم...';
      buttonLabel = 'تفعيل الهاتف الأم';
    } else if (status == MotherLockStatus.activeHere) {
      icon = Icons.verified_user;
      color = const Color(0xFF1B5E20);
      title = 'مفعّل على هذا الجهاز';
      buttonLabel = 'إلغاء قفل الهاتف الأم';
      onPressed = () => _toggleMotherLock(false);
    } else if (status == MotherLockStatus.lockedElsewhere) {
      icon = Icons.lock;
      color = Colors.orange.shade800;
      title = 'مقفّل على جهاز آخر';
      buttonLabel = 'التفعيل مقفّل';
    } else {
      icon = Icons.lock_open;
      color = Colors.grey.shade700;
      title = 'غير مفعّل';
      buttonLabel = 'تفعيل الهاتف الأم';
      onPressed = () => _toggleMotherLock(true);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(fontWeight: FontWeight.bold, color: color),
                  ),
                ),
              ],
            ),
            if (info != null &&
                info.status != MotherLockStatus.inactive &&
                info.ownerEmail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('بريد الهاتف الأم: ${info.ownerEmail}'),
            ],
            const SizedBox(height: 10),
            FilledButton(
              onPressed: isLoading ? null : onPressed,
              child: isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(buttonLabel),
            ),
            if (status == MotherLockStatus.lockedElsewhere) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: isLoading ? null : _confirmForceUnlock,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                ),
                icon: const Icon(Icons.admin_panel_settings),
                label: const Text('فك القفل (إداري)'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _signInWithGoogle() async {
    if (widget.firebaseInitError != null) {
      _showSnack('Firebase غير مهيأ على هذا البناء.');
      return;
    }
    try {
      await _saveLocalSnapshot(user: _currentUser);
      final account = await _googleSignIn.signIn();
      if (account == null) return;
      final auth = await account.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: auth.accessToken,
        idToken: auth.idToken,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);
    } catch (e) {
      _showSnack('فشل تسجيل الدخول بحساب Google: $e');
    }
  }

  Future<void> _signOutGoogle() async {
    await _saveLocalSnapshot(user: _currentUser);
    await _googleSignIn.signOut();
    await FirebaseAuth.instance.signOut();
  }

  Future<void> _loadAccountVaultAndSubscribe(User user) async {
    final db = FirebaseFirestore.instance;
    final vaultId = 'acc_${user.uid}';
    final vaultRef = db.collection('account_vaults').doc(vaultId);
    final snap = await vaultRef.get();

    if (!snap.exists || snap.data() == null) {
      // مستودع جديد خاص بهذا الحساب فقط، ولا يُنسخ من حساب سابق
      final emptyWarehouses = [
        WarehouseStore(
          id: 'w1',
          name: 'المخزن الرئيسي',
          branch: _branchCtrl.text.isEmpty ? 'الفرع الرئيسي' : _branchCtrl.text,
          vertical: BusinessVertical.general,
          items: [],
        ),
      ];
      await vaultRef.set({
        'ownerUid': user.uid,
        'ownerEmail': user.email,
        'branch': _branchCtrl.text,
        'activeWarehouseIndex': 0,
        'warehouses': emptyWarehouses.map((w) => w.toMap()).toList(),
        'invoices': const [],
        'movements': const [],
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    _subscribeToAccountVault(vaultId, user);
  }

  InvoiceRecord? _safeInvoiceFromMap(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return InvoiceRecord.fromMap(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  StockMovement? _safeMovementFromMap(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return StockMovement.fromMap(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  void _subscribeToAccountVault(String vaultId, User user) {
    _cancelSub(_teamSub);
    setState(() {
      _accountDocId = vaultId;
      syncStatus = 'مستودع الحساب: ${user.email ?? vaultId}';
    });

    _teamSub = FirebaseFirestore.instance
        .collection('account_vaults')
        .doc(vaultId)
        .snapshots()
        .listen((doc) async {
      final data = doc.data();
      if (data == null || !mounted) return;
      if (data['ownerUid'] != null && data['ownerUid'] != user.uid) return;
      _applyStatePayload(data);
      await _saveLocalSnapshot(user: user);
      if (mounted) {
        setState(() {
          syncStatus = 'متزامن مع حساب غوغل (${user.email ?? user.uid})';
        });
      }
    });
  }

  Future<void> _persistAllState() async {
    await _saveLocalSnapshot(user: _currentUser);

    final user = _currentUser;
    final vaultId = _accountDocId;
    if (user == null || vaultId == null || widget.firebaseInitError != null) {
      return;
    }

    await FirebaseFirestore.instance.collection('account_vaults').doc(vaultId).set({
      'ownerUid': user.uid,
      'ownerEmail': user.email,
      'branch': _branchCtrl.text,
      'activeWarehouseIndex': activeWarehouseIndex,
      'warehouses': warehouses.map((w) => w.toMap()).toList(),
      'invoices': invoices.take(300).map((e) => e.toMap()).toList(),
      'movements': movements.take(600).map((e) => e.toMap()).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _fetchExchangeRateFromSpTodayOnly() async {
    setState(() => isLoadingRate = true);
    try {
      final res = await http.get(
        Uri.parse('https://sp-today.com/'),
        headers: {'User-Agent': 'Mozilla/5.0 (Android 14; Mobile)'},
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final cleanText = res.body
            .replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll('&nbsp;', ' ')
            .replaceAll(',', '');
        final match = RegExp(
          r'(?:USD|دولار)[^\d]{0,40}(\d+(?:\.\d{1,2})?)',
          caseSensitive: false,
        ).firstMatch(cleanText);
        final parsed = double.tryParse(match?.group(1) ?? '');
        if (parsed != null && parsed > 0 && mounted) {
          setState(() {
            usdToNewSypRate = parsed;
            rateSource = 'sp-today.com';
            lastRateUpdatedAt = DateTime.now();
          });
        }
      }
    } catch (_) {
      if (mounted) setState(() => rateSource = 'تعذر الوصول لـ sp-today.com');
    } finally {
      if (mounted) setState(() => isLoadingRate = false);
    }
  }

  Future<String?> _captureOrPickImage(BuildContext ctx) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: ctx,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('تصوير بالكاميرا'),
              onTap: () => Navigator.pop(sheetCtx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('اختيار من المعرض'),
              onTap: () => Navigator.pop(sheetCtx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return null;
    try {
      final file = await _picker.pickImage(source: source, imageQuality: 75);
      return file?.path;
    } catch (e) {
      _showSnack('تعذر فتح الكاميرا: $e');
      return null;
    }
  }

  String formatMoney(double newSypAmount) {
    if (showInNewSyp) return '${newSypAmount.toStringAsFixed(1)} ل.س جديدة';
    final usd = usdToNewSypRate > 0 ? newSypAmount / usdToNewSypRate : 0.0;
    return r'$' + usd.toStringAsFixed(2);
  }

  String _formatQty(ProductItem item) {
    final q = item.unit.allowFractions
        ? item.quantity.toStringAsFixed(2)
        : item.quantity.toStringAsFixed(0);
    return '$q ${item.unit.label}';
  }

  double get currentStockValueNewSyp =>
      currentWarehouse.items.fold(0.0, (sum, p) => sum + p.totalSellValue);

  void _recordMovement({
    required ProductItem item,
    required StockMovementType type,
    required double delta,
    String? targetWarehouseId,
    String? invoiceId,
    String? serialNumber,
    String note = '',
  }) {
    movements.add(StockMovement(
      id: 'm_${DateTime.now().microsecondsSinceEpoch}',
      itemId: item.id,
      itemName: item.name,
      warehouseId: currentWarehouse.id,
      targetWarehouseId: targetWarehouseId,
      type: type,
      quantityDelta: delta,
      unitCost: item.costPrice,
      unitPrice: item.sellPrice,
      invoiceId: invoiceId,
      serialNumber: serialNumber,
      note: note,
      createdAt: DateTime.now(),
    ));
  }

  void _addToCartDialog(ProductItem item) {
    final template = currentWarehouse.template;
    final qtyCtrl = TextEditingController(
      text: item.unit.allowFractions ? '0.5' : '1',
    );
    final serialCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('إضافة إلى الفاتورة: ${item.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('المتوفر: ${_formatQty(item)} • السعر: ${formatMoney(item.sellPrice)}'),
            const SizedBox(height: 10),
            TextField(
              controller: qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'الكمية (${item.unit.label})',
                border: const OutlineInputBorder(),
              ),
            ),
            if (template.requireSerialPerUnit) ...[
              const SizedBox(height: 10),
              TextField(
                controller: serialCtrl,
                decoration: const InputDecoration(
                  labelText: 'IMEI / الرقم التسلسلي (اختياري)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
              if (qty <= 0 || qty > item.quantity) {
                _showSnack('أدخل كمية صحيحة لا تتجاوز المتوفر.');
                return;
              }
              setState(() {
                _cartLines.add(InvoiceLine(
                  itemId: item.id,
                  itemName: item.name,
                  code: item.code,
                  unit: item.unit,
                  quantity: qty,
                  unitCost: item.costPrice,
                  unitPrice: item.sellPrice,
                  serialNumber: serialCtrl.text.trim().isEmpty
                      ? null
                      : serialCtrl.text.trim(),
                ));
              });
              Navigator.pop(ctx);
              _showSnack('تمت إضافة "${item.name}" إلى الفاتورة (${_cartLines.length} سطر).');
            },
            child: const Text('إضافة للفاتورة'),
          ),
        ],
      ),
    );
  }

  void _openCartCheckoutSheet() {
    if (_cartLines.isEmpty) {
      _showSnack('سلة الفاتورة فارغة.');
      return;
    }
    final customerCtrl = TextEditingController(text: 'زبون نقدي');
    final phoneCtrl = TextEditingController();
    final discountCtrl = TextEditingController(text: '0');
    final notesCtrl = TextEditingController();
    PaymentMethod paymentMethod = PaymentMethod.cash;
    final subtotal = _cartLines.fold(0.0, (s, l) => s + l.lineTotal);
    final paidCtrl = TextEditingController(text: subtotal.toStringAsFixed(1));

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final discount = double.tryParse(discountCtrl.text.trim()) ?? 0;
          final grandTotal = (subtotal - discount).clamp(0.0, double.infinity);

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              left: 16,
              right: 16,
              top: 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'إصدار فاتورة مبيع (${_cartLines.length} أصناف)',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  ..._cartLines.map(
                    (l) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${l.itemName} × ${l.quantity} ${l.unit.label}'),
                      subtitle: l.serialNumber == null
                          ? null
                          : Text('S/N: ${l.serialNumber}'),
                      trailing: Text(formatMoney(l.lineTotal)),
                    ),
                  ),
                  const Divider(),
                  TextField(
                    controller: customerCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الزبون',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'هاتف الزبون (اختياري)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<PaymentMethod>(
                    initialValue: paymentMethod,
                    decoration: const InputDecoration(
                      labelText: 'طريقة الدفع',
                      border: OutlineInputBorder(),
                    ),
                    items: PaymentMethod.values
                        .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setModalState(() {
                        paymentMethod = v;
                        if (v == PaymentMethod.credit) {
                          paidCtrl.text = '0';
                        } else {
                          paidCtrl.text = grandTotal.toStringAsFixed(1);
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: discountCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'الخصم',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setModalState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: paidCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'المدفوع',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات الفاتورة',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'الإجمالي النهائي: ${formatMoney(grandTotal)}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: () async {
                      final paid = double.tryParse(paidCtrl.text.trim()) ?? 0;
                      final invId = 'inv_${DateTime.now().millisecondsSinceEpoch}';
                      final invNumber = _nextInvoiceNumber++;

                      for (final line in _cartLines) {
                        final idx = currentWarehouse.items
                            .indexWhere((p) => p.id == line.itemId);
                        if (idx == -1 ||
                            currentWarehouse.items[idx].quantity < line.quantity) {
                          _showSnack('الكمية غير كافية للصنف: ${line.itemName}');
                          return;
                        }
                      }

                      final record = InvoiceRecord(
                        id: invId,
                        invoiceNumber: invNumber,
                        warehouseId: currentWarehouse.id,
                        warehouseName: currentWarehouse.name,
                        kind: InvoiceKind.sale,
                        paymentMethod: paymentMethod,
                        customerOrSupplierName: customerCtrl.text.trim().isEmpty
                            ? 'زبون نقدي'
                            : customerCtrl.text.trim(),
                        customerPhone: phoneCtrl.text.trim(),
                        currencyLabel: showInNewSyp ? 'ل.س جديدة' : 'USD',
                        exchangeRate: usdToNewSypRate,
                        lines: List<InvoiceLine>.from(_cartLines),
                        discount: discount,
                        paidAmount: paid,
                        notes: notesCtrl.text.trim(),
                        createdAt: DateTime.now(),
                      );

                      setState(() {
                        for (final line in _cartLines) {
                          final itemIdx = currentWarehouse.items
                              .indexWhere((p) => p.id == line.itemId);
                          if (itemIdx == -1) continue;
                          final item = currentWarehouse.items[itemIdx];
                          final updatedQty = (item.quantity - line.quantity)
                              .clamp(0.0, double.infinity);
                          currentWarehouse.items[itemIdx] =
                              item.copyWith(quantity: updatedQty);
                          _recordMovement(
                            item: item,
                            type: StockMovementType.saleOut,
                            delta: -line.quantity,
                            invoiceId: invId,
                            serialNumber: line.serialNumber,
                            note: 'فاتورة #$invNumber',
                          );
                        }
                        invoices.add(record);
                        _cartLines.clear();
                      });

                      await _persistAllState();
                      if (ctx.mounted) Navigator.pop(ctx);
                      _showInvoicePreviewDialog(record);
                    },
                    icon: const Icon(Icons.receipt_long),
                    label: const Text('اعتماد الفاتورة وتخريج المخزون'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showInvoicePreviewDialog(InvoiceRecord? rawInv) {
    final inv = rawInv;
    if (inv == null) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('فاتورة #${inv.invoiceNumber} • ${inv.warehouseName}'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('الزبون: ${inv.customerOrSupplierName}'),
              if (inv.customerPhone.isNotEmpty) Text('الهاتف: ${inv.customerPhone}'),
              Text('الدفع: ${inv.paymentMethod.label}'),
              Text(
                'التاريخ: ${inv.createdAt.year}-${inv.createdAt.month.toString().padLeft(2, '0')}-${inv.createdAt.day.toString().padLeft(2, '0')}',
              ),
              const Divider(),
              ...inv.lines.map(
                (l) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text('${l.itemName} × ${l.quantity}')),
                      Text(formatMoney(l.lineTotal)),
                    ],
                  ),
                ),
              ),
              const Divider(),
              Text('المجموع: ${formatMoney(inv.subtotal)}'),
              if (inv.discount > 0) Text('الخصم: ${formatMoney(inv.discount)}'),
              Text(
                'الإجمالي النهائي: ${formatMoney(inv.grandTotal)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text('المدفوع: ${formatMoney(inv.paidAmount)}'),
              if (inv.remainingDebt > 0)
                Text(
                  'المتبقي (ذمم): ${formatMoney(inv.remainingDebt)}',
                  style: TextStyle(color: Colors.red.shade700),
                ),
              if (inv.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('ملاحظات: ${inv.notes}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ],
      ),
    );
  }

  void _addWarehouseDialog() {
    final nameCtrl = TextEditingController();
    final branchCtrl = TextEditingController(text: _branchCtrl.text);
    BusinessVertical selectedVertical = BusinessVertical.general;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('إضافة مخزن / متجر جديد'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم المخزن',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: branchCtrl,
                  decoration: const InputDecoration(
                    labelText: 'الفرع',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<BusinessVertical>(
                  initialValue: selectedVertical,
                  decoration: const InputDecoration(
                    labelText: 'قالب المهنة / النشاط',
                    border: OutlineInputBorder(),
                  ),
                  items: BusinessVertical.values
                      .map((v) => DropdownMenuItem(value: v, child: Text(v.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedVertical = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                setState(() {
                  warehouses.add(WarehouseStore(
                    id: 'w_${DateTime.now().millisecondsSinceEpoch}',
                    name: nameCtrl.text.trim(),
                    branch: branchCtrl.text.trim().isEmpty
                        ? _branchCtrl.text
                        : branchCtrl.text.trim(),
                    vertical: selectedVertical,
                    items: [],
                  ));
                  activeWarehouseIndex = warehouses.length - 1;
                });
                await _persistAllState();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteProductItem(ProductItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الصنف'),
        content: Text('هل تريد حذف "${item.name}" نهائياً من هذا المخزن؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      currentWarehouse.items.removeWhere((p) => p.id == item.id);
    });
    await _persistAllState();
    _showSnack('تم حذف "${item.name}".');
  }

  void _editProductDialog(ProductItem item) {
    final template = currentWarehouse.template;
    final codeCtrl = TextEditingController(text: item.code);
    final nameCtrl = TextEditingController(text: item.name);
    final qtyCtrl = TextEditingController(
      text: item.unit.allowFractions
          ? item.quantity.toStringAsFixed(2)
          : item.quantity.toStringAsFixed(0),
    );
    final costCtrl = TextEditingController(text: item.costPrice.toStringAsFixed(1));
    final priceCtrl = TextEditingController(text: item.sellPrice.toStringAsFixed(1));
    final serialCtrl = TextEditingController(text: item.serialNumbers.join(', '));
    UnitType unit = item.unit;
    String? pickedImagePath = item.imageUrl;

    final attrCtrls = {
      for (final f in template.extraFields)
        f.key: TextEditingController(text: item.attributes[f.key] ?? ''),
    };

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            left: 16,
            right: 16,
            top: 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تعديل صنف: ${item.name}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await _captureOrPickImage(ctx);
                    if (path != null) setModalState(() => pickedImagePath = path);
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    pickedImagePath == null ? 'تصوير / اختيار صورة' : 'تم إرفاق صورة',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: codeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'الكود',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<UnitType>(
                        initialValue: unit,
                        decoration: const InputDecoration(
                          labelText: 'الوحدة',
                          border: OutlineInputBorder(),
                        ),
                        items: template.allowedUnits
                            .map((u) => DropdownMenuItem(value: u, child: Text(u.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModalState(() => unit = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'الكمية',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'سعر الكلفة',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'سعر المبيع',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (template.requireSerialPerUnit) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: serialCtrl,
                    decoration: const InputDecoration(
                      labelText: 'الأرقام التسلسلية / IMEI (مفصولة بفاصلة)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                for (final f in template.extraFields) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: attrCtrls[f.key],
                    decoration: InputDecoration(
                      labelText: f.label,
                      hintText: f.hint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    final qty = double.tryParse(qtyCtrl.text.trim()) ?? -1;
                    final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
                    final price = double.tryParse(priceCtrl.text.trim()) ?? -1;
                    if (nameCtrl.text.trim().isEmpty || qty < 0 || price < 0) {
                      _showSnack('تحقق من الاسم والكمية والسعر.');
                      return;
                    }
                    final attrs = <String, String>{};
                    for (final entry in attrCtrls.entries) {
                      final val = entry.value.text.trim();
                      if (val.isNotEmpty) attrs[entry.key] = val;
                    }
                    final serials = serialCtrl.text
                        .split(',')
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList();

                    setState(() {
                      final idx =
                          currentWarehouse.items.indexWhere((p) => p.id == item.id);
                      if (idx != -1) {
                        currentWarehouse.items[idx] = item.copyWith(
                          name: nameCtrl.text.trim(),
                          code: codeCtrl.text.trim().isEmpty
                              ? item.code
                              : codeCtrl.text.trim(),
                          unit: unit,
                          quantity: qty,
                          costPrice: cost,
                          sellPrice: price,
                          imageUrl: pickedImagePath,
                          serialNumbers: serials,
                          attributes: attrs,
                        );
                      }
                    });
                    await _persistAllState();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('حفظ التعديلات'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _addOrRestockDialog({ProductItem? existing}) {
    final target = existing;
    final isRestock = target != null;
    final template = currentWarehouse.template;
    final nextCode = '${currentWarehouse.items.length + 1}';

    final codeCtrl = TextEditingController(text: target?.code ?? nextCode);
    final nameCtrl = TextEditingController(text: target?.name ?? '');
    final qtyCtrl = TextEditingController(
      text: isRestock ? (target.unit.allowFractions ? '1.0' : '10') : '1',
    );
    final costCtrl = TextEditingController(
      text: target != null ? target.costPrice.toStringAsFixed(1) : '0',
    );
    final priceCtrl = TextEditingController(
      text: target != null ? target.sellPrice.toStringAsFixed(1) : '',
    );
    final serialCtrl = TextEditingController();
    UnitType unit = target?.unit ?? template.defaultUnit;
    String? pickedImagePath = target?.imageUrl;

    final attrCtrls = {
      for (final f in template.extraFields)
        f.key: TextEditingController(text: target?.attributes[f.key] ?? ''),
    };

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            left: 16,
            right: 16,
            top: 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isRestock
                      ? 'إدخال / زيادة مخزون: ${target.name}'
                      : 'إضافة صنف جديد (${template.vertical.label})',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await _captureOrPickImage(ctx);
                    if (path != null) setModalState(() => pickedImagePath = path);
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    pickedImagePath == null ? 'تصوير / اختيار صورة' : 'تم إرفاق صورة',
                  ),
                ),
                const SizedBox(height: 10),
                if (!isRestock) ...[
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الصنف',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: codeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'الكود / الباركود',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<UnitType>(
                          initialValue: unit,
                          decoration: const InputDecoration(
                            labelText: 'الوحدة',
                            border: OutlineInputBorder(),
                          ),
                          items: template.allowedUnits
                              .map((u) => DropdownMenuItem(value: u, child: Text(u.label)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModalState(() => unit = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: isRestock ? 'الكمية المضافة (+)' : 'الكمية',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'سعر الكلفة',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'سعر المبيع',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (template.requireSerialPerUnit) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: serialCtrl,
                    decoration: const InputDecoration(
                      labelText: 'IMEI / الرقم التسلسلي (اختياري)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (!isRestock)
                  for (final f in template.extraFields) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: attrCtrls[f.key],
                      decoration: InputDecoration(
                        labelText: f.label,
                        hintText: f.hint,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                    final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
                    final price = double.tryParse(priceCtrl.text.trim()) ?? -1;
                    if (qty <= 0) return;

                    setState(() {
                      if (target != null) {
                        final idx = currentWarehouse.items
                            .indexWhere((p) => p.id == target.id);
                        final newSerials = List<String>.from(target.serialNumbers);
                        if (serialCtrl.text.trim().isNotEmpty) {
                          newSerials.add(serialCtrl.text.trim());
                        }
                        final updated = target.copyWith(
                          quantity: target.quantity + qty,
                          costPrice: cost > 0 ? cost : target.costPrice,
                          sellPrice: price >= 0 ? price : target.sellPrice,
                          imageUrl: pickedImagePath ?? target.imageUrl,
                          serialNumbers: newSerials,
                        );
                        if (idx != -1) currentWarehouse.items[idx] = updated;
                        _recordMovement(
                          item: updated,
                          type: StockMovementType.stockIn,
                          delta: qty,
                          serialNumber: serialCtrl.text.trim().isEmpty
                              ? null
                              : serialCtrl.text.trim(),
                          note: 'إدخال بضاعة',
                        );
                      } else {
                        if (nameCtrl.text.trim().isEmpty || price < 0) return;
                        final attrs = <String, String>{};
                        for (final entry in attrCtrls.entries) {
                          final val = entry.value.text.trim();
                          if (val.isNotEmpty) attrs[entry.key] = val;
                        }
                        final newItem = ProductItem(
                          id: 'p_${DateTime.now().millisecondsSinceEpoch}',
                          warehouseId: currentWarehouse.id,
                          code: codeCtrl.text.trim().isEmpty
                              ? nextCode
                              : codeCtrl.text.trim(),
                          barcode: attrs['barcode'] ?? '',
                          name: nameCtrl.text.trim(),
                          unit: unit,
                          quantity: qty,
                          costPrice: cost,
                          sellPrice: price,
                          imageUrl: pickedImagePath,
                          serialNumbers: serialCtrl.text.trim().isEmpty
                              ? const []
                              : [serialCtrl.text.trim()],
                          attributes: attrs,
                        );
                        currentWarehouse.items.add(newItem);
                        _recordMovement(
                          item: newItem,
                          type: StockMovementType.stockIn,
                          delta: qty,
                          note: 'إضافة صنف جديد',
                        );
                      }
                    });
                    await _persistAllState();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: Text(isRestock ? 'تأكيد الإدخال' : 'إضافة'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInventoryTab() {
    final items = currentWarehouse.items;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.inventory_2_outlined, size: 52, color: Colors.grey),
              const SizedBox(height: 10),
              const Text(
                'المخزن فارغ حالياً',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'اضغط على "إضافة صنف" للبدء بإدخال منتجاتك.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 110),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final item = items[i];
        final attrSummary = item.attributes.values.take(2).join(' • ');
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text('كود: ${item.code} • المتوفر: ${_formatQty(item)}'),
                          if (attrSummary.isNotEmpty)
                            Text(
                              attrSummary,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade700,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: 'تعديل الصنف',
                      onPressed: () => _editProductDialog(item),
                    ),
                    IconButton(
                      icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                      tooltip: 'حذف الصنف',
                      onPressed: () => _deleteProductItem(item),
                    ),
                    if (item.imageUrl != null && File(item.imageUrl!).existsSync())
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(item.imageUrl!),
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                        ),
                      )
                    else
                      const Icon(Icons.inventory_2, size: 32),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: item.quantity > 0 ? () => _addToCartDialog(item) : null,
                      icon: const Icon(Icons.add_shopping_cart),
                      label: const Text('فاتورة'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _addOrRestockDialog(existing: item),
                      icon: const Icon(Icons.add),
                      label: const Text('إدخال'),
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'البيع : ${formatMoney(item.sellPrice)}',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                        ),
                        Text(
                          'الإجمالي : ${formatMoney(item.totalSellValue)}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey.shade900,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSalesAndReportsTab() {
    final wInvoices = invoices
        .whereType<InvoiceRecord>()
        .where((inv) => inv.warehouseId == currentWarehouse.id)
        .toList();
    final summary = switch (_reportPeriodIndex) {
      1 => StoreAnalyticsEngine.last7DaysSummary(
          invoices,
          warehouseId: currentWarehouse.id,
        ),
      2 => StoreAnalyticsEngine.thisMonthSummary(
          invoices,
          warehouseId: currentWarehouse.id,
        ),
      _ => StoreAnalyticsEngine.todaySummary(
          invoices,
          warehouseId: currentWarehouse.id,
        ),
    };

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('يومي')),
            ButtonSegment(value: 1, label: Text('أسبوعي')),
            ButtonSegment(value: 2, label: Text('شهري')),
          ],
          selected: {_reportPeriodIndex},
          onSelectionChanged: (s) => setState(() => _reportPeriodIndex = s.first),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                _metricRow('إجمالي المبيعات', formatMoney(summary['salesTotal'] ?? 0)),
                _metricRow('صافي الربح التقديري', formatMoney(summary['netProfit'] ?? 0)),
                _metricRow('المقبوض نقداً', formatMoney(summary['cashCollected'] ?? 0)),
                _metricRow('ذمم / آجل مفتوحة', formatMoney(summary['openReceivables'] ?? 0)),
                _metricRow('إدخال / مشتريات', formatMoney(summary['purchasesTotal'] ?? 0)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'الفواتير المسجلة',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 6),
        if (wInvoices.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('لا توجد فواتير مسجلة في هذا المخزن.')),
          )
        else
          ...wInvoices.reversed.map((inv) {
            return Card(
              child: ListTile(
                title: Text('فاتورة #${inv.invoiceNumber} • ${inv.customerOrSupplierName}'),
                subtitle: Text('${inv.lines.length} أصناف • ${inv.paymentMethod.label}'),
                trailing: Text(
                  formatMoney(inv.grandTotal),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () => _showInvoicePreviewDialog(inv),
              ),
            );
          }),
      ],
    );
  }

  Widget _metricRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildWarehousesTab() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        TextField(
          controller: _branchCtrl,
          decoration: const InputDecoration(
            labelText: 'الفرع الافتراضي',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => _persistAllState(),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _addWarehouseDialog,
          icon: const Icon(Icons.add_business),
          label: const Text('إضافة مخزن / نشاط جديد'),
        ),
        const SizedBox(height: 12),
        ...List.generate(warehouses.length, (i) {
          final w = warehouses[i];
          return Card(
            child: ListTile(
              title: Text(w.name),
              subtitle: Text('${w.branch} • ${w.vertical.label}'),
              trailing: i == activeWarehouseIndex
                  ? const Icon(Icons.check_circle, color: Color(0xFF1B5E20))
                  : null,
              onTap: () async {
                setState(() => activeWarehouseIndex = i);
                await _persistAllState();
              },
            ),
          );
        }),
      ],
    );
  }

  Widget _buildGoogleAccountTab() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.account_circle, size: 36),
            title: Text(_currentUser?.email ?? 'غير مسجّل (وضع محلي)'),
            subtitle: Text(syncStatus),
            trailing: FilledButton(
              onPressed: _currentUser == null ? _signInWithGoogle : _signOutGoogle,
              child: Text(_currentUser == null ? 'ربط' : 'فصل'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'كل حساب غوغل يملك مستودعاً مستقلاً خاصاً به. التبديل إلى حساب آخر يفتح مستودعاً جديداً فارغاً ولا ينقل بيانات الحساب السابق.',
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildMotherDeviceCard(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      'المخزون والبيع',
      'الفواتير والتقارير',
      'المخازن والفرع',
      'حساب غوغل',
    ];
    final rateTime = lastRateUpdatedAt == null
        ? ''
        : '${lastRateUpdatedAt!.hour.toString().padLeft(2, '0')}:${lastRateUpdatedAt!.minute.toString().padLeft(2, '0')}:${lastRateUpdatedAt!.second.toString().padLeft(2, '0')}';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF1B5E20),
          foregroundColor: Colors.white,
          title: Text('تيم • ${currentWarehouse.name}'),
          actions: [
            if (_cartLines.isNotEmpty)
              IconButton(
                icon: Badge(
                  label: Text('${_cartLines.length}'),
                  child: const Icon(Icons.receipt_long),
                ),
                onPressed: _openCartCheckoutSheet,
                tooltip: 'إتمام الفاتورة',
              ),
            IconButton(
              icon: const Icon(Icons.currency_exchange),
              onPressed: () => setState(() => showInNewSyp = !showInNewSyp),
              tooltip: 'تبديل العملة',
            ),
            IconButton(
              icon: isLoadingRate
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.refresh),
              onPressed: _fetchExchangeRateFromSpTodayOnly,
              tooltip: 'تحديث سعر الصرف',
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(46),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(tabs.length, (index) {
                  final selected = _selectedTab == index;
                  return TextButton(
                    onPressed: () => setState(() => _selectedTab = index),
                    style: TextButton.styleFrom(
                      foregroundColor: selected ? Colors.white : Colors.white70,
                    ),
                    child: Text(
                      tabs[index],
                      style: TextStyle(
                        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
        floatingActionButton: _selectedTab == 0
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_cartLines.isNotEmpty) ...[
                    FloatingActionButton.extended(
                      heroTag: 'checkout_fab',
                      backgroundColor: const Color(0xFF1B5E20),
                      foregroundColor: Colors.white,
                      onPressed: _openCartCheckoutSheet,
                      icon: const Icon(Icons.receipt_long),
                      label: Text('فاتورة (${_cartLines.length})'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  FloatingActionButton.extended(
                    heroTag: 'add_item_fab',
                    backgroundColor: const Color(0xFFB7E1A1),
                    foregroundColor: const Color(0xFF1B5E20),
                    onPressed: () => _addOrRestockDialog(),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة صنف'),
                  ),
                ],
              )
            : null,
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: const Color(0xFFFFF3C4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Chip(
                    label: Text(showInNewSyp ? '✓ ل.س جديدة' : r'✓ دولار $'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'العملة: ${showInNewSyp ? "ل.س جديدة" : "USD"} | 1\$ = $usdToNewSypRate ($rateSource)'
                      '${rateTime.isEmpty ? "" : "\nآخر تحديث: $rateTime"}',
                      style: const TextStyle(fontSize: 12),
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _selectedTab,
                children: [
                  _buildInventoryTab(),
                  _buildSalesAndReportsTab(),
                  _buildWarehousesTab(),
                  _buildGoogleAccountTab(),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Flexible(child: Text('قيمة المخزون الحالي')),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      formatMoney(currentStockValueNewSyp),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

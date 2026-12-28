import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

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

class ProductItem {
  String id;
  String code;
  String name;
  int qty;
  double priceNewSyp;
  String? imagePath;

  ProductItem({
    required this.id,
    required this.code,
    required this.name,
    required this.qty,
    required this.priceNewSyp,
    this.imagePath,
  });

  double get totalNewSyp => qty * priceNewSyp;

  Map<String, dynamic> toMap() => {
        'id': id,
        'code': code,
        'name': name,
        'qty': qty,
        'priceNewSyp': priceNewSyp,
        'imagePath': imagePath,
      };

  factory ProductItem.fromMap(Map<String, dynamic> map) => ProductItem(
        id: (map['id'] ?? '').toString(),
        code: (map['code'] ?? '').toString(),
        name: (map['name'] ?? '').toString(),
        qty: (map['qty'] as num?)?.toInt() ?? 0,
        priceNewSyp: (map['priceNewSyp'] as num?)?.toDouble() ?? 0.0,
        imagePath: map['imagePath']?.toString(),
      );
}

class SaleEntry {
  final String warehouseId;
  final String itemCode;
  final String itemName;
  final int qtySold;
  final double unitPriceNewSyp;
  final DateTime timestamp;
  final String? proofImagePath;
  final String? soldByEmail;

  SaleEntry({
    required this.warehouseId,
    required this.itemCode,
    required this.itemName,
    required this.qtySold,
    required this.unitPriceNewSyp,
    required this.timestamp,
    this.proofImagePath,
    this.soldByEmail,
  });

  double get totalNewSyp => qtySold * unitPriceNewSyp;
}

class WarehouseStore {
  final String id;
  String name;
  String branch;
  final List<ProductItem> items;

  WarehouseStore({
    required this.id,
    required this.name,
    required this.branch,
    required this.items,
  });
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
  bool showInNewSyp = true;
  bool isMotherDevice = true;
  double usdToNewSypRate = 141.5;
  String rateSource = 'sp-today.com';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  User? _currentUser;
  String? _teamId;
  Object? _teamSub;
  Object? _authSub;

  late final TextEditingController _branchCtrl;
  String syncStatus = 'محلي (بانتظار ربط Firebase لحساب غوغل)';

  final List<WarehouseStore> warehouses = [
    WarehouseStore(
      id: 'w1',
      name: 'المخزن الرئيسي',
      branch: 'الفرع الرئيسي',
      items: [
        ProductItem(
          id: 'p1',
          code: '1',
          name: 'وصلات',
          qty: 50,
          priceNewSyp: 715.0,
        ),
        ProductItem(
          id: 'p2',
          code: '1',
          name: 'كفر',
          qty: 0,
          priceNewSyp: 0.0,
        ),
      ],
    ),
  ];
  int activeWarehouseIndex = 0;
  final List<SaleEntry> sales = [];

  WarehouseStore get currentWarehouse => warehouses[activeWarehouseIndex];

  void _cancelSub(Object? sub) {
    if (sub == null) return;
    try {
      (sub as dynamic).cancel();
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _branchCtrl = TextEditingController(text: 'دمشق - المركز');

    if (widget.firebaseInitError != null) {
      syncStatus = 'وضع محلي فقط (تعذر تهيئة Firebase)';
    } else {
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (!mounted) return;
        setState(() => _currentUser = user);
        if (user != null) {
          _loadUserTeamAndSubscribe(user);
        } else {
          _cancelSub(_teamSub);
          _teamSub = null;
          setState(() {
            _teamId = null;
            syncStatus = 'غير مسجّل — اضغط لربط حساب Google';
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
    _rateTimer?.cancel();
    _branchCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _signInWithGoogle() async {
    if (widget.firebaseInitError != null) {
      _showSnack('Firebase غير مهيأ على هذا البناء.');
      return;
    }
    try {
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
    await _googleSignIn.signOut();
    await FirebaseAuth.instance.signOut();
  }

  Future<void> _loadUserTeamAndSubscribe(User user) async {
    final db = FirebaseFirestore.instance;
    final userRef = db.collection('users').doc(user.uid);
    final snap = await userRef.get();
    String? teamId = snap.data()?['teamId'] as String?;

    if (teamId == null || teamId.isEmpty) {
      teamId = 'team_${user.uid.substring(0, 8)}';
      await userRef.set({
        'email': user.email,
        'teamId': teamId,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await db.collection('teams').doc(teamId).set({
        'name': 'فريق ${user.displayName ?? user.email ?? "تيم"}',
        'ownerId': user.uid,
        'members': FieldValue.arrayUnion([user.uid]),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    _subscribeToTeam(teamId);
  }

  void _subscribeToTeam(String teamId) {
    _cancelSub(_teamSub);
    setState(() {
      _teamId = teamId;
      syncStatus = 'متصل بفريق: $teamId';
    });

    _teamSub = FirebaseFirestore.instance
        .collection('teams')
        .doc(teamId)
        .snapshots()
        .listen((doc) {
      final data = doc.data();
      if (data == null || !mounted) return;
      final rawWarehouses = data['warehouses'] as List<dynamic>?;
      if (rawWarehouses == null || rawWarehouses.isEmpty) return;

      final parsed = rawWarehouses.map((entry) {
        final wMap = Map<String, dynamic>.from(entry as Map);
        final rawItems = (wMap['items'] as List<dynamic>? ?? []);
        return WarehouseStore(
          id: (wMap['id'] ?? 'w').toString(),
          name: (wMap['name'] ?? 'مخزن').toString(),
          branch: (wMap['branch'] ?? '').toString(),
          items: rawItems
              .map((i) => ProductItem.fromMap(Map<String, dynamic>.from(i as Map)))
              .toList(),
        );
      }).toList();

      setState(() {
        warehouses
          ..clear()
          ..addAll(parsed);
        if (activeWarehouseIndex >= warehouses.length) activeWarehouseIndex = 0;
        syncStatus = 'تمت المزامنة مع الفريق ($teamId)';
      });
    });
  }

  Future<void> _syncWarehousesToCloud() async {
    final user = _currentUser;
    final teamId = _teamId;
    if (user == null || teamId == null || widget.firebaseInitError != null) {
      return;
    }

    final payload = warehouses
        .map((w) => {
              'id': w.id,
              'name': w.name,
              'branch': w.branch,
              'items': w.items.map((p) => p.toMap()).toList(),
            })
        .toList();

    await FirebaseFirestore.instance.collection('teams').doc(teamId).set({
      'warehouses': payload,
      'members': FieldValue.arrayUnion([user.uid]),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> _joinOrCreateTeamDialog() async {
    final user = _currentUser;
    if (user == null) {
      _showSnack('سجّل الدخول بحساب Google أولاً.');
      return;
    }
    final ctrl = TextEditingController(text: _teamId ?? '');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ربط / الانضمام إلى فريق مشترك'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'معرف الفريق (Team ID)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () async {
              final id = ctrl.text.trim();
              if (id.isEmpty) return;
              final db = FirebaseFirestore.instance;
              await db.collection('users').doc(user.uid).set({
                'email': user.email,
                'teamId': id,
              }, SetOptions(merge: true));
              await db.collection('teams').doc(id).set({
                'members': FieldValue.arrayUnion([user.uid]),
                'updatedAt': FieldValue.serverTimestamp(),
              }, SetOptions(merge: true));
              _subscribeToTeam(id);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('انضمام ومزامنة'),
          ),
        ],
      ),
    );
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

  double get currentStockValueNewSyp =>
      currentWarehouse.items.fold(0.0, (sum, p) => sum + p.totalNewSyp);

  void _addWarehouseDialog() {
    final nameCtrl = TextEditingController();
    final branchCtrl = TextEditingController(text: _branchCtrl.text);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة مخزن / متجر جديد'),
        content: Column(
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
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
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
                  items: [],
                ));
                activeWarehouseIndex = warehouses.length - 1;
              });
              await _syncWarehousesToCloud();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('حفظ'),
          ),
        ],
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
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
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
    await _syncWarehousesToCloud();
    _showSnack('تم حذف "${item.name}".');
  }

  void _editProductDialog(ProductItem item) {
    final codeCtrl = TextEditingController(text: item.code);
    final nameCtrl = TextEditingController(text: item.name);
    final qtyCtrl = TextEditingController(text: '${item.qty}');
    final priceCtrl =
        TextEditingController(text: item.priceNewSyp.toStringAsFixed(1));
    String? pickedImagePath = item.imagePath;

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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'تعديل صنف: ${item.name}',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) setModalState(() => pickedImagePath = path);
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(
                  pickedImagePath == null
                      ? 'تصوير / اختيار صورة'
                      : 'تم إرفاق صورة',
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
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'الكود',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'الكمية الإجمالية',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'سعر القطعة (ل.س جديدة)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? -1;
                  final price = double.tryParse(priceCtrl.text.trim()) ?? -1;
                  if (nameCtrl.text.trim().isEmpty || qty < 0 || price < 0) {
                    _showSnack('تحقق من الاسم والكمية والسعر.');
                    return;
                  }
                  setState(() {
                    item.name = nameCtrl.text.trim();
                    item.code = codeCtrl.text.trim().isEmpty
                        ? item.code
                        : codeCtrl.text.trim();
                    item.qty = qty;
                    item.priceNewSyp = price;
                    item.imagePath = pickedImagePath;
                  });
                  await _syncWarehousesToCloud();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('حفظ التعديلات'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addOrRestockDialog({ProductItem? existing}) {
    final target = existing;
    final isRestock = target != null;
    final nextCode = '${currentWarehouse.items.length + 1}';
    final codeCtrl = TextEditingController(text: target?.code ?? nextCode);
    final nameCtrl = TextEditingController(text: target?.name ?? '');
    final qtyCtrl = TextEditingController(text: isRestock ? '10' : '50');
    final priceCtrl = TextEditingController(
      text: target != null ? target.priceNewSyp.toStringAsFixed(1) : '',
    );
    String? pickedImagePath = target?.imagePath;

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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isRestock ? 'زيادة مخزون: ${target.name}' : 'إضافة صنف جديد',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) setModalState(() => pickedImagePath = path);
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(
                  pickedImagePath == null
                      ? 'تصوير / اختيار صورة'
                      : 'تم إرفاق صورة',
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
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'الكود',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: isRestock ? 'الزيادة (+)' : 'العدد',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'سعر القطعة (ل.س جديدة)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  final price = double.tryParse(priceCtrl.text.trim()) ?? -1;
                  if (qty <= 0) return;
                  setState(() {
                    if (target != null) {
                      target.qty += qty;
                      if (price >= 0) target.priceNewSyp = price;
                      if (pickedImagePath != null) {
                        target.imagePath = pickedImagePath;
                      }
                    } else {
                      if (nameCtrl.text.trim().isEmpty || price < 0) return;
                      currentWarehouse.items.add(ProductItem(
                        id: 'p_${DateTime.now().millisecondsSinceEpoch}',
                        code: codeCtrl.text.trim().isEmpty
                            ? nextCode
                            : codeCtrl.text.trim(),
                        name: nameCtrl.text.trim(),
                        qty: qty,
                        priceNewSyp: price,
                        imagePath: pickedImagePath,
                      ));
                    }
                  });
                  await _syncWarehousesToCloud();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(isRestock ? 'تأكيد الزيادة' : 'إضافة'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _sellDialog(ProductItem item) {
    final qtyCtrl = TextEditingController(text: '1');
    String? saleProofPath;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('مبيع: ${item.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('المتوفر: ${item.qty}'),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'الكمية المباعة',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) setDialogState(() => saleProofPath = path);
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(
                  saleProofPath == null ? 'إرفاق إثبات بيع' : 'تم الإرفاق',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final soldQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                if (soldQty <= 0 || soldQty > item.qty) {
                  _showSnack('أدخل كمية صحيحة لا تتجاوز المتوفر.');
                  return;
                }
                setState(() {
                  item.qty -= soldQty;
                  sales.add(SaleEntry(
                    warehouseId: currentWarehouse.id,
                    itemCode: item.code,
                    itemName: item.name,
                    qtySold: soldQty,
                    unitPriceNewSyp: item.priceNewSyp,
                    timestamp: DateTime.now(),
                    proofImagePath: saleProofPath,
                    soldByEmail: _currentUser?.email,
                  ));
                });
                await _syncWarehousesToCloud();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('تأكيد البيع'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInventoryTab() {
    final items = currentWarehouse.items;
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 90),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final item = items[i];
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
                          Text('كود: ${item.code} • المتوفر: ${item.qty}'),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: 'تعديل الصنف',
                      onPressed: () => _editProductDialog(item),
                    ),
                    IconButton(
                      icon:
                          Icon(Icons.delete_outline, color: Colors.red.shade700),
                      tooltip: 'حذف الصنف',
                      onPressed: () => _deleteProductItem(item),
                    ),
                    if (item.imagePath != null &&
                        File(item.imagePath!).existsSync())
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(item.imagePath!),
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
                      onPressed: item.qty > 0 ? () => _sellDialog(item) : null,
                      icon: const Icon(Icons.point_of_sale),
                      label: const Text('مبيع'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _addOrRestockDialog(existing: item),
                      icon: const Icon(Icons.add),
                      label: const Text('زيادة'),
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'القطعة : ${formatMoney(item.priceNewSyp)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                          ),
                        ),
                        Text(
                          'الإجمالي : ${formatMoney(item.totalNewSyp)}',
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

  Widget _buildSalesTab() {
    final wSales =
        sales.where((s) => s.warehouseId == currentWarehouse.id).toList();
    if (wSales.isEmpty) {
      return const Center(child: Text('لا توجد مبيعات مسجلة في هذا المخزن.'));
    }
    return ListView.builder(
      itemCount: wSales.length,
      itemBuilder: (ctx, i) {
        final s = wSales[wSales.length - 1 - i];
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: ListTile(
            title: Text('${s.itemName} (الكمية: ${s.qtySold})'),
            subtitle: Text('الإجمالي: ${formatMoney(s.totalNewSyp)}'),
            trailing: Text(
              '${s.timestamp.hour.toString().padLeft(2, '0')}:${s.timestamp.minute.toString().padLeft(2, '0')}',
            ),
          ),
        );
      },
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
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _addWarehouseDialog,
          icon: const Icon(Icons.add_business),
          label: const Text('إضافة مخزن جديد'),
        ),
        const SizedBox(height: 12),
        ...List.generate(warehouses.length, (i) {
          final w = warehouses[i];
          return Card(
            child: ListTile(
              title: Text(w.name),
              subtitle: Text(w.branch),
              trailing: i == activeWarehouseIndex
                  ? const Icon(Icons.check_circle, color: Color(0xFF1B5E20))
                  : null,
              onTap: () => setState(() => activeWarehouseIndex = i),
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
            title: Text(_currentUser?.email ?? 'غير مسجّل'),
            subtitle: Text(syncStatus),
            trailing: FilledButton(
              onPressed:
                  _currentUser == null ? _signInWithGoogle : _signOutGoogle,
              child: Text(_currentUser == null ? 'ربط' : 'فصل'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: SwitchListTile(
            title: const Text('هذا الجهاز هو الهاتف الأم (الأساسي)'),
            subtitle:
                const Text('تعديلات الهاتف الأم تُعتمد وتُفرض على بقية الأجهزة'),
            value: isMotherDevice,
            onChanged: (val) => setState(() => isMotherDevice = val),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _joinOrCreateTeamDialog,
          icon: const Icon(Icons.group_add),
          label: const Text('تغيير / الانضمام إلى فريق'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      'المخزون والبيع',
      'المبيعات',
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
                      foregroundColor:
                          selected ? Colors.white : Colors.white70,
                    ),
                    child: Text(
                      tabs[index],
                      style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
        floatingActionButton: _selectedTab == 0
            ? FloatingActionButton.extended(
                backgroundColor: const Color(0xFFB7E1A1),
                foregroundColor: const Color(0xFF1B5E20),
                onPressed: () => _addOrRestockDialog(),
                icon: const Icon(Icons.add),
                label: const Text('إضافة صنف'),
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
                    label: Text(
                      showInNewSyp ? '✓ ل.س جديدة' : r'✓ دولار $',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'العملة: ${showInNewSyp ? "ل.س جديدة" : "USD"} | 1\$ = $usdToNewSypRate ($rateSource)'
                      '${rateTime.isEmpty ? "" : "\nآخر تحديث: $rateTime"}',
                      style: const TextStyle(fontSize: 12),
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
                  _buildSalesTab(),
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
                  const Text('قيمة المخزون الحالي'),
                  Text(
                    formatMoney(currentStockValueNewSyp),
                    style: const TextStyle(fontWeight: FontWeight.bold),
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

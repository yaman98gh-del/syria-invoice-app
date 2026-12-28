import 'dart:async';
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
        'code': code,
        'name': name,
        'qty': qty,
        'priceNewSyp': priceNewSyp,
        'imagePath': imagePath,
      };

  factory ProductItem.fromMap(String id, Map<String, dynamic> map) =>
      ProductItem(
        id: id,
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

  bool showInNewSyp = true;
  double usdToNewSypRate = 142.0;
  String rateSource = 'افتراضي (142.0)';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  User? _currentUser;
  String? _teamId;
  StreamSubscription<DocumentSnapshot>>? _teamSub;
  StreamSubscription<User?>? _authSub;

  late final TextEditingController _merchantCtrl;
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
      ],
    ),
  ];
  int activeWarehouseIndex = 0;
  final List<SaleEntry> sales = [];

  WarehouseStore get currentWarehouse => warehouses[activeWarehouseIndex];

  @override
  void initState() {
    super.initState();
    _merchantCtrl = TextEditingController(text: 'الفرع الرئيسي');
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
          _teamSub?.cancel();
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
    _authSub?.cancel();
    _teamSub?.cancel();
    _rateTimer?.cancel();
    _merchantCtrl.dispose();
    _branchCtrl.dispose();
    super.dispose();
  }

  Future<void> _signInWithGoogle() async {
    if (widget.firebaseInitError != null) {
      _showSnack('Firebase غير مهيأ على هذا البناء.');
      return;
    }
    try {
      final GoogleSignInAccount? account = await _googleSignIn.signIn();
      if (account == null) return;
      final GoogleSignInAuthentication auth = await account.authentication;
      final OAuthCredential credential = GoogleAuthProvider.credential(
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
    _teamSub?.cancel();
    setState(() {
      _teamId = teamId;
      syncStatus = 'متصل بفريق: $teamId';
    });

    final teamDoc = FirebaseFirestore.instance.collection('teams').doc(teamId);
    _teamSub = teamDoc.snapshots().listen((doc) {
      final data = doc.data();
      if (data == null || !mounted) return;
      final rawWarehouses = data['warehouses'] as List<dynamic>?;
      if (rawWarehouses == null || rawWarehouses.isEmpty) return;

      final parsed = <WarehouseStore>[];
      for (var i = 0; i < rawWarehouses.length; i++) {
        final wMap = Map<String, dynamic>.from(rawWarehouses[i] as Map);
        final rawItems = (wMap['items'] as List<dynamic>? ?? []);
        final items = <ProductItem>[];
        for (var j = 0; j < rawItems.length; j++) {
          final itemMap = Map<String, dynamic>.from(rawItems[j] as Map);
          items.add(ProductItem.fromMap('item_${i}_$j', itemMap));
        }
        parsed.add(
          WarehouseStore(
            id: (wMap['id'] ?? 'w_$i').toString(),
            name: (wMap['name'] ?? 'مخزن').toString(),
            branch: (wMap['branch'] ?? '').toString(),
            items: items,
          ),
        );
      }

      setState(() {
        warehouses
          ..clear()
          ..addAll(parsed);
        if (activeWarehouseIndex >= warehouses.length) {
          activeWarehouseIndex = 0;
        }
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
            hintText: 'مثال: team_12345678',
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

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _fetchExchangeRateFromSpTodayOnly() async {
    setState(() => isLoadingRate = true);
    try {
      final res = await http
          .get(
            Uri.parse('https://sp-today.com/'),
            headers: {
              'User-Agent': 'Mozilla/5.0 (Android 14; Mobile)',
              'Accept': 'text/html,application/xhtml+xml',
            },
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final cleanText = res.body
            .replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll('&nbsp;', ' ')
            .replaceAll(',', '');
        final usdMatch = RegExp(
          r'(?:USD|دولار)[^\d]{0,40}(\d+(?:\.\d{1,2})?)',
          caseSensitive: false,
        ).firstMatch(cleanText);
        final parsed = double.tryParse(usdMatch?.group(1) ?? '');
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
      final XFile? file =
          await _picker.pickImage(source: source, imageQuality: 75);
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

  void _sellDialog(ProductItem item) {
    final qtyCtrl = TextEditingController(text: '1');
    String? saleProofPath;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('بيع: ${item.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('المتوفر في ${currentWarehouse.name}: ${item.qty}'),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'الكمية المباعة (-)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final path = await _captureOrPickImage(ctx);
                  if (path != null) {
                    setDialogState(() => saleProofPath = path);
                  }
                },
                icon: const Icon(Icons.camera_alt),
                label: Text(
                  saleProofPath == null ? 'إرفاق إثبات بيع' : 'تم إرفاق الإثبات',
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
                  sales.add(
                    SaleEntry(
                      warehouseId: currentWarehouse.id,
                      itemCode: item.code,
                      itemName: item.name,
                      qtySold: soldQty,
                      unitPriceNewSyp: item.priceNewSyp,
                      timestamp: DateTime.now(),
                      proofImagePath: saleProofPath,
                      soldByEmail: _currentUser?.email,
                    ),
                  );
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

  @override
  Widget build(BuildContext context) {
    final items = currentWarehouse.items;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('تيم — ${currentWarehouse.name}'),
          actions: [
            IconButton(
              icon: const Icon(Icons.group_add),
              tooltip: 'إدارة الفريق',
              onPressed: _joinOrCreateTeamDialog,
            ),
            IconButton(
              icon: Icon(
                _currentUser == null ? Icons.login : Icons.account_circle,
              ),
              tooltip: _currentUser == null
                  ? 'ربط حساب Google'
                  : _currentUser!.email ?? 'حساب Google',
              onPressed: _currentUser == null ? _signInWithGoogle : _signOutGoogle,
            ),
          ],
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '$syncStatus | السعر: $rateSource (${lastRateUpdatedAt == null ? "—" : "${lastRateUpdatedAt!.hour}:${lastRateUpdatedAt!.minute}"})',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (ctx, i) {
                  final item = items[i];
                  return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: ListTile(
                      title: Text('${item.name} (${item.code})'),
                      subtitle: Text(
                        'الكمية: ${item.qty} | السعر: ${formatMoney(item.priceNewSyp)}',
                      ),
                      trailing: FilledButton(
                        onPressed: () => _sellDialog(item),
                        child: const Text('بيع'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

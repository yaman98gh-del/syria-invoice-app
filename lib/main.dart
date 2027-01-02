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
import 'package:package_info_plus/package_info_plus.dart';
import 'package:team_app/models/erp_models.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_settings.dart';
import 'core/industry/industry_engine.dart';
import 'core/industry/industry_profile.dart';
import 'core/industry/industry_registry.dart';
import 'core/industry/industry_type.dart';
import 'security/activation_gate.dart';
import 'security/pin_hasher.dart';
import 'services/industry_stock_service.dart';
import 'services/mother_device_service.dart';

typedef VaultMap = Map<String, dynamic>;
typedef VaultList = List<VaultMap>;
typedef AuthSub = StreamSubscription<User?>;
typedef VaultSub = StreamSubscription<DocumentSnapshot<VaultMap>>;
typedef MotherSub = StreamSubscription<MotherLockInfo>;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await appSettings.load();
  String? firebaseError;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    firebaseError = e.toString();
  }
  runApp(TeamApp(firebaseInitError: firebaseError));
}

IndustryType _mapVerticalToIndustryType(BusinessVertical vertical) {
  switch (vertical) {
    case BusinessVertical.general:
      return IndustryType.general;
    case BusinessVertical.roastery:
      return IndustryType.roastery;
    case BusinessVertical.mobileShop:
      return IndustryType.mobileShop;
    case BusinessVertical.laptopComputer:
      return IndustryType.laptopComputer;
    case BusinessVertical.homeAppliances:
      return IndustryType.homeAppliances;
    case BusinessVertical.supermarket:
      return IndustryType.supermarket;
    case BusinessVertical.apparelFootwear:
      return IndustryType.apparelFootwear;
    case BusinessVertical.pharmacy:
      return IndustryType.pharmacy;
    case BusinessVertical.buildingMaterials:
      return IndustryType.buildingMaterials;
  }
}

BusinessVertical _mapIndustryTypeToVertical(IndustryType type) {
  switch (type) {
    case IndustryType.general:
      return BusinessVertical.general;
    case IndustryType.roastery:
      return BusinessVertical.roastery;
    case IndustryType.mobileShop:
      return BusinessVertical.mobileShop;
    case IndustryType.laptopComputer:
      return BusinessVertical.laptopComputer;
    case IndustryType.homeAppliances:
      return BusinessVertical.homeAppliances;
    case IndustryType.supermarket:
      return BusinessVertical.supermarket;
    case IndustryType.apparelFootwear:
      return BusinessVertical.apparelFootwear;
    case IndustryType.pharmacy:
      return BusinessVertical.pharmacy;
    case IndustryType.buildingMaterials:
      return BusinessVertical.buildingMaterials;
  }
}

class TeamApp extends StatelessWidget {
  final String? firebaseInitError;
  const TeamApp({super.key, this.firebaseInitError});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        appSettings,
        IndustrySessionController.instance,
      ]),
      builder: (context, _) {
        final industryProfile = IndustrySessionController.instance.profile;
        final baseTheme = appSettings.themeData;
        final industryTheme = ThemeData(
          useMaterial3: baseTheme.useMaterial3,
          brightness: baseTheme.brightness,
          colorScheme: ColorScheme.fromSeed(
            seedColor: industryProfile.primaryColor,
            brightness: baseTheme.brightness,
          ),
        );

        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: tr('تيم', 'Team'),
          locale: appSettings.locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: industryTheme,
          home: ActivationGate(
            firebaseInitError: firebaseInitError,
            child: TeamHomeScreen(firebaseInitError: firebaseInitError),
          ),
        );
      },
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
  IndustryType get industryType => _mapVerticalToIndustryType(vertical);
  IndustryProfile get industryProfile => IndustryRegistry.of(industryType);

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
        'industryType': industryType.code,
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
    final parsedItems = <ProductItem>[];
    for (final entry in rawItems) {
      if (entry is! Map) continue;
      final itemMap = Map<String, dynamic>.from(entry);
      if (itemMap['sellPrice'] == null && itemMap['priceNewSyp'] != null) {
        itemMap['sellPrice'] = itemMap['priceNewSyp'];
      }
      if (itemMap['quantity'] == null && itemMap['qty'] != null) {
        itemMap['quantity'] = itemMap['qty'];
      }
      if (itemMap['imageUrl'] == null && itemMap['imagePath'] != null) {
        itemMap['imageUrl'] = itemMap['imagePath'];
      }
      parsedItems.add(ProductItem.fromMap(itemMap, defaultWarehouseId: wId));
    }

    final rawVertical = wMap['vertical']?.toString();
    final resolvedVertical = (rawVertical != null && rawVertical.isNotEmpty)
        ? BusinessVertical.fromId(rawVertical)
        : _mapIndustryTypeToVertical(
            IndustryType.fromCode(wMap['industryType']?.toString()),
          );

    return WarehouseStore(
      id: wId,
      name: (wMap['name'] ?? 'المخزن الرئيسي').toString(),
      branch: (wMap['branch'] ?? 'الفرع الرئيسي').toString(),
      vertical: resolvedVertical,
      phone: (wMap['phone'] ?? '').toString(),
      address: (wMap['address'] ?? '').toString(),
      invoiceFooterNote:
          (wMap['invoiceFooterNote'] ?? 'شكراً لتعاملكم معنا').toString(),
      items: parsedItems,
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
  final IndustryStockService _stockService = const IndustryStockService();
  final GoogleSignIn _googleSignIn = GoogleSignIn();

  int _selectedTab = 0;
  int _reportPeriodIndex = 0;
  bool showInNewSyp = true;
  late final MotherDeviceService _motherService;
  MotherSub? _motherSub;
  VaultSub? _vaultSub;
  AuthSub? _authSub;
  MotherLockInfo? _motherInfo;
  String? _motherError;
  bool isLoading = false;
  bool _updateCheckStarted = false;
  String _deviceId = '';
  String _lastDataSignature = '';
  Map<String, dynamic>? _remoteEdit;
  bool _suppressNextVaultApply = false;
  double usdToNewSypRate = 141.5;
  String rateSource = 'sp-today.com';
  DateTime? lastRateUpdatedAt;
  bool isLoadingRate = false;
  Timer? _rateTimer;

  User? _currentUser;
  String? _accountDocId;

  late final TextEditingController _branchCtrl;
  String Function() _syncStatusText = () => tr(
      'محلي (بياناتك محفوظة على الجهاز وتصمد بعد التحديث)',
      'Local (your data is saved on this device)');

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

  void _syncIndustryWithActiveWarehouse() {
    final w = currentWarehouse;
    final session = IndustrySessionController.instance;
    if (session.isOwner) {
      session.bindActivatedDevice(
        branchId: w.id,
        branchName: '${w.branch} - ${w.name}',
        industryType: w.industryType,
        isOwner: true,
        deviceId: _deviceId.isNotEmpty ? _deviceId : null,
      );
    }
  }

  String get _activeVaultId {
    final docId = _accountDocId;
    if (docId != null && docId.isNotEmpty) return docId;
    final user = _currentUser;
    if (user != null) return 'acc_${user.uid}';
    return '';
  }

  String _storageKeyForUser(User? user) {
    if (user == null) return 'guest_local';
    return 'acc_${user.uid}';
  }

  File _localStoreFile(String scopeKey) {
    final safeKey = scopeKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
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
        'industryType': currentWarehouse.industryType.code,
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
                branch:
                    _branchCtrl.text.isEmpty ? 'الفرع الرئيسي' : _branchCtrl.text,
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
        _syncIndustryWithActiveWarehouse();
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
        final parsed = <WarehouseStore>[];
        for (final entry in rawWarehouses) {
          if (entry is! Map) continue;
          parsed.add(WarehouseStore.fromMap(Map<String, dynamic>.from(entry)));
        }
        if (parsed.isNotEmpty) {
          warehouses
            ..clear()
            ..addAll(parsed);
          activeWarehouseIndex = (data['activeWarehouseIndex'] as int? ?? 0)
              .clamp(0, warehouses.length - 1);
        }
      } else {
        warehouses
          ..clear()
          ..add(
            WarehouseStore(
              id: 'w1',
              name: 'المخزن الرئيسي',
              branch:
                  _branchCtrl.text.isEmpty ? 'الفرع الرئيسي' : _branchCtrl.text,
              vertical: BusinessVertical.general,
              items: [],
            ),
          );
        activeWarehouseIndex = 0;
      }

      invoices.clear();
      if (rawInvoices != null) {
        for (final raw in rawInvoices) {
          final inv = _safeInvoiceFromMap(raw);
          if (inv != null) invoices.add(inv);
        }
      }

      movements.clear();
      if (rawMovements != null) {
        for (final raw in rawMovements) {
          final mov = _safeMovementFromMap(raw);
          if (mov != null) movements.add(mov);
        }
      }

      final maxNum = invoices.fold<int>(
        1000,
        (prev, inv) => inv.invoiceNumber > prev ? inv.invoiceNumber : prev,
      );
      _nextInvoiceNumber = (data['nextInvoiceNumber'] as int?) ?? (maxNum + 1);
      if (_nextInvoiceNumber <= maxNum) _nextInvoiceNumber = maxNum + 1;
    });
    _syncIndustryWithActiveWarehouse();
  }

  @override
  void initState() {
    super.initState();
    appSettings.addListener(_onSettingsChanged);
    IndustrySessionController.instance.addListener(_onSettingsChanged);
    _branchCtrl = TextEditingController(text: 'دمشق - المركز');
    unawaited(_loadLocalSnapshot(user: null));

    if (widget.firebaseInitError != null) {
      _syncStatusText = () => tr(
          'وضع محلي فقط (محفوظ على الجهاز ضد التحديثات)',
          'Local mode only (saved on this device)');
    } else {
      _motherService = MotherDeviceService();
      unawaited(
        _motherService.getOrCreateDeviceId().then((id) => _deviceId = id),
      );
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) async {
        if (!mounted) return;
        setState(() => _currentUser = user);
        await _vaultSub?.cancel();
        _vaultSub = null;
        _watchMotherLock(user);
        _remoteEdit = null;
        _lastDataSignature = '';

        if (user != null) {
          await _loadLocalSnapshot(user: user);
          await _loadAccountVaultAndSubscribe(user);
          _scheduleUpdateCheck();
        } else {
          await _loadLocalSnapshot(user: null);
          if (!mounted) return;
          setState(() {
            _accountDocId = null;
            _syncStatusText = () => tr(
                'وضع محلي غير مربوط — بياناتك محفوظة عند التحديث',
                'Not linked — data is saved locally');
          });
        }
      });
    }

    unawaited(_fetchExchangeRateFromSpTodayOnly());
    _rateTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_fetchExchangeRateFromSpTodayOnly()),
    );
  }

  void _scheduleUpdateCheck() {
    if (_updateCheckStarted || widget.firebaseInitError != null) return;
    _updateCheckStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(
        const Duration(seconds: 1),
        () => unawaited(_checkForAppUpdate()),
      );
    });
  }

  Future<void> _checkForAppUpdate() async {
    if (!mounted || widget.firebaseInitError != null) return;
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentCode = int.tryParse(packageInfo.buildNumber) ?? 0;

      final snap = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('release')
          .get();
      final data = snap.data();
      if (data == null || !mounted) return;

      final latestCode = (data['latestVersionCode'] as num?)?.toInt() ?? 0;
      final latestName = (data['latestVersionName'] ?? '').toString().trim();
      final apkUrl = (data['apkUrl'] ?? '').toString().trim();
      final forceUpdate = data['forceUpdate'] == true;
      final notesAr = (data['notesAr'] ?? '').toString().trim();

      if (latestCode <= currentCode || apkUrl.isEmpty) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: !forceUpdate,
        builder: (ctx) => PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            title: Text(
              latestName.isEmpty
                  ? tr('يتوفر تحديث جديد', 'Update available')
                  : tr('يتوفر تحديث جديد ($latestName)',
                      'Update available ($latestName)'),
            ),
            content: Text(
              notesAr.isNotEmpty
                  ? notesAr
                  : tr('ثبّت الإصدار الأحدث للحصول على آخر التحسينات.',
                      'Install the latest version for new improvements.'),
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('لاحقاً', 'Later')),
                ),
              FilledButton(
                onPressed: () async {
                  final uri = Uri.tryParse(apkUrl);
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: Text(tr('تحديث الآن', 'Update now')),
              ),
            ],
          ),
        ),
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_authSub?.cancel());
    unawaited(_vaultSub?.cancel());
    unawaited(_motherSub?.cancel());
    appSettings.removeListener(_onSettingsChanged);
    IndustrySessionController.instance.removeListener(_onSettingsChanged);
    _rateTimer?.cancel();
    _branchCtrl.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  String get _dataSignature => jsonEncode([
        warehouses.map((w) => w.toMap()).toList(),
        invoices.map((e) => e.toMap()).toList(),
        movements.map((e) => e.toMap()).toList(),
      ], toEncodable: (value) => value.toString());

  void _detectRemoteEdit(Map<String, dynamic> data) {
    final editId = (data['lastEditId'] ?? '').toString();
    final device = (data['lastEditDeviceId'] ?? '').toString();
    if (editId.isEmpty || editId == appSettings.lastSeenEditId) return;
    if (_deviceId.isEmpty || device == _deviceId) return;
    setState(() {
      _remoteEdit = {
        'id': editId,
        'email': (data['lastEditEmail'] ?? '').toString(),
        'device': device,
        'payload': <String, dynamic>{
          'branch': data['branch'],
          'activeWarehouseIndex': data['activeWarehouseIndex'],
          'warehouses': data['warehouses'],
          'invoices': data['invoices'],
          'movements': data['movements'],
        },
      };
    });
  }

  Future<void> _acceptRemoteEdit() async {
    final edit = _remoteEdit;
    if (edit == null) return;
    final editId = (edit['id'] ?? '').toString();
    final rawPayload = edit['payload'];
    if (rawPayload is Map) {
      _applyStatePayload(Map<String, dynamic>.from(rawPayload));
      _suppressNextVaultApply = true;
      await _persistAllState();
    }
    if (editId.isNotEmpty) {
      appSettings.markEditSeen(editId);
    }
    if (mounted) {
      setState(() => _remoteEdit = null);
      _showSnack(tr('تم قبول التعديلات وتطبيقها على جميع المخزون.',
          'Changes accepted and applied across all inventory.'));
    }
  }

  Future<void> _rejectRemoteEdit() async {
    final edit = _remoteEdit;
    if (edit == null) return;
    final editId = (edit['id'] ?? '').toString();
    if (editId.isNotEmpty) {
      appSettings.markEditSeen(editId);
    }
    _suppressNextVaultApply = true;
    await _persistAllState();
    if (mounted) {
      setState(() => _remoteEdit = null);
      _showSnack(tr('تم رفض التعديلات والإبقاء على نسخة الهاتف الأم.',
          'Changes rejected; mother phone inventory kept.'));
    }
  }

  Widget _buildRemoteEditBanner() {
    final edit = _remoteEdit;
    if (edit == null || _motherInfo?.status != MotherLockStatus.activeHere) {
      return const SizedBox.shrink();
    }
    final email = (edit['email'] ?? '').toString();
    final device = (edit['device'] ?? '').toString();
    return MaterialBanner(
      backgroundColor: Theme.of(context).colorScheme.tertiaryContainer,
      leading: const Icon(Icons.notifications_active),
      content: Text(tr(
        'وصلت تعديلات من هاتف آخر ($email)\n$device',
        'Changes arrived from another phone ($email)\n$device',
      )),
      actions: [
        TextButton(
          onPressed: isLoading ? null : () => unawaited(_rejectRemoteEdit()),
          child: Text(tr('رفض', 'Reject')),
        ),
        FilledButton(
          onPressed: isLoading ? null : () => unawaited(_acceptRemoteEdit()),
          child: Text(tr('قبول', 'Accept')),
        ),
      ],
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _watchMotherLock(User? user) {
    unawaited(_motherSub?.cancel());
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
    if (error is MotherLockException) {
      if (!appSettings.isEnglish) return error.toString();
      return switch (error.code) {
        'LOCKED_BY_OTHER' => 'Another mother phone is already active.',
        'NOT_OWNER_DEVICE' => 'Only the mother phone can release the lock.',
        'NOT_PRIMARY_MOTHER_DEVICE' =>
          'Only the primary mother device can change or unlock.',
        'NOT_OWNER_ACCOUNT' => 'Sign in with the owner account.',
        'INVALID_PIN' => 'The PIN must be 6 to 12 digits.',
        'WRONG_PIN' => 'Wrong PIN.',
        'TOO_MANY_ATTEMPTS' => 'Too many attempts. Try again in 15 minutes.',
        _ => 'The device ID could not be saved.',
      };
    }
    if (error is FirebaseException) {
      if (error.code == 'permission-denied') {
        return tr('لا تملك صلاحية تنفيذ هذه العملية.',
            'You do not have permission for this action.');
      }
      if (error.code == 'unavailable') {
        return tr(
            'تعذر الاتصال بالخادم. تحقق من الإنترنت ثم أعد المحاولة.',
            'Cannot reach the server. Check the internet and retry.');
      }
    }
    return tr('تعذر تنفيذ العملية. تحقق من الاتصال ثم أعد المحاولة.',
        'The operation failed. Check the connection and retry.');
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
    if (user == null || isLoading) return;
    String? pin;
    if (enable) {
      pin = await showDialog<String>(
        context: context,
        builder: (_) => const _PinDialog(confirm: true),
      );
      if (pin == null || !mounted || _currentUser?.uid != user.uid) return;
    }
    await _runMotherAction(() async {
      await _motherService.toggleLock(
        user: user,
        vaultId: 'acc_${user.uid}',
        enable: enable,
        pin: pin,
        branchId: currentWarehouse.id,
        branchName: '${currentWarehouse.branch} - ${currentWarehouse.name}',
        industryType: currentWarehouse.industryType,
      );
      return enable
          ? tr('تم تفعيل الهاتف الأم.', 'Mother phone activated.')
          : tr('تم إلغاء قفل الهاتف الأم.', 'Mother phone lock released.');
    });
  }

  Future<void> _confirmForceUnlock() async {
    final user = _currentUser;
    if (user == null || isLoading) return;
    if (_motherInfo?.canAdminUnlockHere != true) {
      _showSnack(tr(
          'فك القفل الإداري متاح فقط للهاتف الأم الأول.',
          'Admin unlock is only available to the primary mother phone.'));
      return;
    }
    final vaultId = 'acc_${user.uid}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('تأكيد فك القفل الإداري', 'Confirm admin unlock')),
        content: Text(
          tr(
              'سيتم إلغاء قفل الهاتف الأم المسجّل على جهاز آخر. استخدم هذا الخيار فقط عند فقدان الجهاز الأم أو تعطله. هل تريد المتابعة؟',
              'The mother phone lock on another device will be released. Use this only if that device is lost or broken. Continue?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('نعم، فك القفل', 'Yes, unlock')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _currentUser?.uid != user.uid) return;

    var pin = '';
    try {
      if (await _motherService.hasUnlockPin(vaultId: vaultId)) {
        if (!mounted) return;
        final entered = await showDialog<String>(
          context: context,
          builder: (_) => const _PinDialog(confirm: false),
        );
        if (entered == null) return;
        pin = entered;
      }
    } catch (e) {
      _showSnack(_motherErrorText(e));
      return;
    }
    if (!mounted || _currentUser?.uid != user.uid) return;
    await _runMotherAction(() async {
      await _motherService.forceUnlock(user: user, vaultId: vaultId, pin: pin);
      return tr('تم فك القفل الإداري.', 'Mother phone lock released.');
    });
  }

  Widget _buildMotherDeviceCard() {
    final user = _currentUser;
    final info = _motherInfo;
    final status = info?.status;
    final canAdminUnlock = info?.canAdminUnlockHere == true;

    final IconData icon;
    final Color color;
    final String title;
    final String buttonLabel;
    VoidCallback? onPressed;

    if (user == null) {
      icon = Icons.phonelink_off;
      color = Colors.grey;
      title = tr('اربط حساب غوغل لإدارة الهاتف الأم',
          'Link a Google account to manage the mother phone');
      buttonLabel = tr('تفعيل الهاتف الأم', 'Activate mother phone');
    } else if (_motherError != null) {
      icon = Icons.error_outline;
      color = Colors.red.shade700;
      title = _motherError!;
      buttonLabel = tr('إعادة المحاولة', 'Retry');
      onPressed = () => _watchMotherLock(user);
    } else if (status == null) {
      icon = Icons.hourglass_empty;
      color = Colors.grey;
      title = tr('جارٍ التحقق من حالة الهاتف الأم...',
          'Checking mother phone status...');
      buttonLabel = tr('تفعيل الهاتف الأم', 'Activate mother phone');
    } else if (status == MotherLockStatus.activeHere) {
      icon = Icons.verified_user;
      color = const Color(0xFF1B5E20);
      title = tr('مفعّل على هذا الجهاز', 'Active on this device');
      buttonLabel = tr('إلغاء قفل الهاتف الأم', 'Release mother phone lock');
      onPressed = canAdminUnlock ? () => _toggleMotherLock(false) : null;
    } else if (status == MotherLockStatus.lockedElsewhere) {
      icon = Icons.lock;
      color = Colors.orange.shade800;
      title = tr('مقفّل على جهاز آخر', 'Locked on another device');
      buttonLabel = tr('التفعيل مقفّل', 'Activation locked');
    } else {
      icon = Icons.lock_open;
      color = Theme.of(context).colorScheme.onSurfaceVariant;
      title = tr('غير مفعّل', 'Not active');
      buttonLabel = tr('تفعيل الهاتف الأم', 'Activate mother phone');
      onPressed = canAdminUnlock ? () => _toggleMotherLock(true) : null;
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
              Text(tr('بريد الهاتف الأم: ${info.ownerEmail}',
                  'Mother phone email: ${info.ownerEmail}')),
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
            if (status == MotherLockStatus.lockedElsewhere &&
                canAdminUnlock) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: isLoading ? null : _confirmForceUnlock,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                ),
                icon: const Icon(Icons.admin_panel_settings),
                label: Text(tr('فك القفل (إداري)', 'Unlock (admin)')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _signInWithGoogle() async {
    if (widget.firebaseInitError != null) {
      _showSnack(tr('Firebase غير مهيأ على هذا البناء.',
          'Firebase is not configured in this build.'));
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
      _showSnack(tr('فشل تسجيل الدخول بحساب Google: $e',
          'Google sign-in failed: $e'));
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
        'industryType': IndustryType.general.code,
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
    unawaited(_vaultSub?.cancel());
    setState(() {
      _accountDocId = vaultId;
      _syncStatusText = () => tr('مستودع الحساب: ${user.email ?? vaultId}',
          'Account vault: ${user.email ?? vaultId}');
    });

    _vaultSub = FirebaseFirestore.instance
        .collection('account_vaults')
        .doc(vaultId)
        .snapshots()
        .listen((doc) async {
      final data = doc.data();
      if (data == null || !mounted) return;
      if (data['ownerUid'] != null && data['ownerUid'] != user.uid) return;
      if (_suppressNextVaultApply) {
        _suppressNextVaultApply = false;
      } else {
        _applyStatePayload(data);
        _lastDataSignature = _dataSignature;
        _detectRemoteEdit(data);
      }
      await _saveLocalSnapshot(user: user);
      if (mounted) {
        setState(() {
          _syncStatusText = () => tr(
              'متزامن مع حساب غوغل (${user.email ?? user.uid})',
              'Synced with Google (${user.email ?? user.uid})');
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

    final signature = _dataSignature;
    final changed = signature != _lastDataSignature;
    _lastDataSignature = signature;
    final deviceId = await _motherService.getOrCreateDeviceId();

    await FirebaseFirestore.instance
        .collection('account_vaults')
        .doc(vaultId)
        .set({
      if (changed)
        'lastEditId': '${deviceId}_${DateTime.now().microsecondsSinceEpoch}',
      if (changed) 'lastEditDeviceId': deviceId,
      if (changed) 'lastEditEmail': user.email ?? '',
      'ownerUid': user.uid,
      'ownerEmail': user.email,
      'branch': _branchCtrl.text,
      'activeWarehouseIndex': activeWarehouseIndex,
      'industryType': currentWarehouse.industryType.code,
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
      if (mounted) {
        setState(() => rateSource =
            tr('تعذر الوصول لـ sp-today.com', 'Cannot reach sp-today.com'));
      }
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
              title: Text(tr('تصوير بالكاميرا', 'Take a photo')),
              onTap: () => Navigator.pop(sheetCtx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: Text(tr('اختيار من المعرض', 'Choose from gallery')),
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
      _showSnack(
          tr('تعذر فتح الكاميرا: $e', 'Could not open the camera: $e'));
      return null;
    }
  }

  String formatMoney(double newSypAmount) {
    if (showInNewSyp) {
      return tr('${newSypAmount.toStringAsFixed(1)} ل.س جديدة',
          '${newSypAmount.toStringAsFixed(1)} new SYP');
    }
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

  Widget _buildIndustryWorkspaceBar() {
    final session = IndustrySessionController.instance;
    final profile = session.profile;
    final colors = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(profile.icon, size: 18, color: profile.primaryColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${profile.titleAr} • ${session.activeBranchName}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                session.isOwner
                    ? tr('وضع المالك', 'Owner')
                    : tr('جهاز فرعي', 'Branch device'),
                style: TextStyle(
                  fontSize: 11,
                  color: profile.primaryColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (profile.posQuickActions.isNotEmpty) ...[
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: profile.posQuickActions.map((action) {
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ActionChip(
                      avatar: Icon(action.icon, size: 16),
                      label: Text(
                        action.labelAr,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () {
                        if (action.presetWeightGrams != null) {
                          _showSnack(tr(
                              'وزن سريع جاهز: ${action.presetWeightGrams!.toStringAsFixed(0)}g',
                              'Weight preset: ${action.presetWeightGrams!.toStringAsFixed(0)}g'));
                        } else if (action.requiresScanner) {
                          _showSnack(tr(
                              'افتح الصنف لاستخدام ${profile.identifierLabelAr}',
                              'Open an item to use ${profile.identifierLabelAr}'));
                        } else {
                          _showStocktakeChecklistSheet(profile);
                        }
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showStocktakeChecklistSheet(IndustryProfile profile) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('قائمة تدقيق الجرد (${profile.titleAr})',
                    'Stocktake checklist (${profile.titleAr})'),
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              for (final step in profile.stocktakeChecklistAr)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(step),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _addToCartDialog(ProductItem item) {
    final template = currentWarehouse.template;
    final profile = IndustrySessionController.instance.profile;
    final qtyCtrl = TextEditingController(
      text: item.unit.allowFractions ? '0.5' : '1',
    );
    final serialCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('إضافة إلى الفاتورة: ${item.name}',
            'Add to invoice: ${item.name}')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(
                'المتوفر: ${_formatQty(item)} • السعر: ${formatMoney(item.sellPrice)}',
                'Available: ${_formatQty(item)} • Price: ${formatMoney(item.sellPrice)}')),
            const SizedBox(height: 10),
            TextField(
              controller: qtyCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: tr('الكمية (${item.unit.label})',
                    'Quantity (${item.unit.label})'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (template.requireSerialPerUnit ||
                profile.supportsWarranty) ...[
              const SizedBox(height: 10),
              TextField(
                controller: serialCtrl,
                decoration: InputDecoration(
                  labelText: profile.identifierLabelAr,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(
            onPressed: () {
              final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0;
              if (qty <= 0 || qty > item.quantity) {
                _showSnack(tr('أدخل كمية صحيحة لا تتجاوز المتوفر.',
                    'Enter a valid quantity within stock.'));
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
              _showSnack(tr(
                  'تمت إضافة "${item.name}" إلى الفاتورة (${_cartLines.length} سطر).',
                  'Added "${item.name}" to the invoice (${_cartLines.length} lines).'));
            },
            child: Text(tr('إضافة للفاتورة', 'Add to invoice')),
          ),
        ],
      ),
    );
  }

  void _openCartCheckoutSheet() {
    if (_cartLines.isEmpty) {
      _showSnack(tr('سلة الفاتورة فارغة.', 'The invoice cart is empty.'));
      return;
    }
    final customerCtrl =
        TextEditingController(text: tr('زبون نقدي', 'Cash customer'));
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
                    tr('إصدار فاتورة مبيع (${_cartLines.length} أصناف)',
                        'New sales invoice (${_cartLines.length} items)'),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  ..._cartLines.map(
                    (l) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          '${l.itemName} × ${l.quantity} ${l.unit.label}'),
                      subtitle: l.serialNumber == null
                          ? null
                          : Text('S/N: ${l.serialNumber}'),
                      trailing: Text(formatMoney(l.lineTotal)),
                    ),
                  ),
                  const Divider(),
                  TextField(
                    controller: customerCtrl,
                    decoration: InputDecoration(
                      labelText: tr('اسم الزبون', 'Customer name'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: tr('هاتف الزبون (اختياري)',
                          'Customer phone (optional)'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<PaymentMethod>(
                    value: paymentMethod,
                    decoration: InputDecoration(
                      labelText: tr('طريقة الدفع', 'Payment method'),
                      border: const OutlineInputBorder(),
                    ),
                    items: PaymentMethod.values
                        .map((m) =>
                            DropdownMenuItem(value: m, child: Text(m.label)))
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
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: tr('الخصم', 'Discount'),
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => setModalState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: paidCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: tr('المدفوع', 'Paid'),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    decoration: InputDecoration(
                      labelText: tr('ملاحظات الفاتورة', 'Invoice notes'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    tr('الإجمالي النهائي: ${formatMoney(grandTotal)}',
                        'Grand total: ${formatMoney(grandTotal)}'),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: () async {
                      final paid = double.tryParse(paidCtrl.text.trim()) ?? 0;
                      final invId =
                          'inv_${DateTime.now().millisecondsSinceEpoch}';
                      final invNumber = _nextInvoiceNumber++;

                      final soldSerials = <String>{};
                      for (final prevInv in invoices) {
                        if (prevInv.warehouseId != currentWarehouse.id) continue;
                        for (final prevLine in prevInv.lines) {
                          final sn = (prevLine.serialNumber ?? '')
                              .trim()
                              .toUpperCase();
                          if (sn.isNotEmpty) soldSerials.add(sn);
                        }
                      }

                      final allWarnings = <String>[];
                      for (final line in _cartLines) {
                        final idx = currentWarehouse.items
                            .indexWhere((p) => p.id == line.itemId);
                        final availableQty = idx == -1
                            ? 0.0
                            : currentWarehouse.items[idx].quantity;

                        final check = _stockService.validateInvoiceLine(
                          industryType: currentWarehouse.industryType,
                          quantity: line.quantity,
                          availableQuantity: availableQty,
                          serialNumber: line.serialNumber,
                          alreadySoldSerials: soldSerials,
                          meta: {
                            if (line.serialNumber != null)
                              'imei': line.serialNumber,
                            if (line.serialNumber != null)
                              'serialNumber': line.serialNumber,
                            'unitType': line.unit.label,
                            'weightGrams': line.quantity * 1000,
                          },
                        );

                        if (!check.isValid) {
                          _showSnack(
                              '${line.itemName}: ${check.errors.first}');
                          return;
                        }
                        allWarnings.addAll(check.warnings);
                      }

                      final record = InvoiceRecord(
                        id: invId,
                        invoiceNumber: invNumber,
                        warehouseId: currentWarehouse.id,
                        warehouseName: currentWarehouse.name,
                        kind: InvoiceKind.sale,
                        paymentMethod: paymentMethod,
                        customerOrSupplierName: customerCtrl.text.trim().isEmpty
                            ? tr('زبون نقدي', 'Cash customer')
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
                          final updatedSerials =
                              List<String>.from(item.serialNumbers);
                          if (line.serialNumber != null &&
                              line.serialNumber!.trim().isNotEmpty) {
                            updatedSerials.removeWhere(
                              (s) =>
                                  s.trim().toUpperCase() ==
                                  line.serialNumber!.trim().toUpperCase(),
                            );
                          }
                          currentWarehouse.items[itemIdx] = item.copyWith(
                            quantity: updatedQty,
                            serialNumbers: updatedSerials,
                          );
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
                      if (allWarnings.isNotEmpty) {
                        _showSnack(allWarnings.first);
                      }
                      _showInvoicePreviewDialog(record);
                    },
                    icon: const Icon(Icons.receipt_long),
                    label: Text(tr('اعتماد الفاتورة وتخريج المخزون',
                        'Confirm invoice and deduct stock')),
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
        title: Text(tr('فاتورة #${inv.invoiceNumber} • ${inv.warehouseName}',
            'Invoice #${inv.invoiceNumber} • ${inv.warehouseName}')),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('الزبون: ${inv.customerOrSupplierName}',
                  'Customer: ${inv.customerOrSupplierName}')),
              if (inv.customerPhone.isNotEmpty)
                Text(tr('الهاتف: ${inv.customerPhone}',
                    'Phone: ${inv.customerPhone}')),
              Text(tr('الدفع: ${inv.paymentMethod.label}',
                  'Payment: ${inv.paymentMethod.label}')),
              Text(
                '${tr('التاريخ', 'Date')}: ${inv.createdAt.year}-${inv.createdAt.month.toString().padLeft(2, '0')}-${inv.createdAt.day.toString().padLeft(2, '0')}',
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
              Text(tr('المجموع: ${formatMoney(inv.subtotal)}',
                  'Subtotal: ${formatMoney(inv.subtotal)}')),
              if (inv.discount > 0)
                Text(tr('الخصم: ${formatMoney(inv.discount)}',
                    'Discount: ${formatMoney(inv.discount)}')),
              Text(
                tr('الإجمالي النهائي: ${formatMoney(inv.grandTotal)}',
                    'Grand total: ${formatMoney(inv.grandTotal)}'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(tr('المدفوع: ${formatMoney(inv.paidAmount)}',
                  'Paid: ${formatMoney(inv.paidAmount)}')),
              if (inv.remainingDebt > 0)
                Text(
                  tr('المتبقي (ذمم): ${formatMoney(inv.remainingDebt)}',
                      'Remaining (debt): ${formatMoney(inv.remainingDebt)}'),
                  style: TextStyle(color: Colors.red.shade700),
                ),
              if (inv.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(tr('ملاحظات: ${inv.notes}', 'Notes: ${inv.notes}')),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('إغلاق', 'Close'))),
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
          title: Text(tr('إضافة مخزن / متجر جديد', 'New warehouse / store')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: tr('اسم المخزن', 'Warehouse name'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: branchCtrl,
                  decoration: InputDecoration(
                    labelText: tr('الفرع', 'Branch'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<BusinessVertical>(
                  value: selectedVertical,
                  decoration: InputDecoration(
                    labelText: tr('قالب المهنة / النشاط', 'Business template'),
                    border: const OutlineInputBorder(),
                  ),
                  items: BusinessVertical.values
                      .map((v) =>
                          DropdownMenuItem(value: v, child: Text(v.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedVertical = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('إلغاء', 'Cancel'))),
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
                _syncIndustryWithActiveWarehouse();
                await _persistAllState();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(tr('حفظ', 'Save')),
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
        title: Text(tr('حذف الصنف', 'Delete item')),
        content: Text(tr('هل تريد حذف "${item.name}" نهائياً من هذا المخزن؟',
            'Permanently delete "${item.name}" from this warehouse?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('حذف', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      currentWarehouse.items.removeWhere((p) => p.id == item.id);
    });
    await _persistAllState();
    _showSnack(tr('تم حذف "${item.name}".', 'Deleted "${item.name}".'));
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
    final costCtrl =
        TextEditingController(text: item.costPrice.toStringAsFixed(1));
    final priceCtrl =
        TextEditingController(text: item.sellPrice.toStringAsFixed(1));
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
                  tr('تعديل صنف: ${item.name}', 'Edit item: ${item.name}'),
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await _captureOrPickImage(ctx);
                    if (path != null) {
                      setModalState(() => pickedImagePath = path);
                    }
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    pickedImagePath == null
                        ? tr('تصوير / اختيار صورة', 'Take / choose photo')
                        : tr('تم إرفاق صورة', 'Photo attached'),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: tr('اسم الصنف', 'Item name'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: codeCtrl,
                        decoration: InputDecoration(
                          labelText: tr('الكود', 'Code'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<UnitType>(
                        value: unit,
                        decoration: InputDecoration(
                          labelText: tr('الوحدة', 'Unit'),
                          border: const OutlineInputBorder(),
                        ),
                        items: template.allowedUnits
                            .map((u) => DropdownMenuItem(
                                value: u, child: Text(u.label)))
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
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: tr('الكمية', 'Quantity'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: tr('سعر الكلفة', 'Cost price'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: tr('سعر المبيع', 'Sale price'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (template.requireSerialPerUnit) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: serialCtrl,
                    decoration: InputDecoration(
                      labelText: tr('الأرقام التسلسلية / IMEI (مفصولة بفاصلة)',
                          'Serial numbers / IMEI (comma separated)'),
                      border: const OutlineInputBorder(),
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
                      _showSnack(tr('تحقق من الاسم والكمية والسعر.',
                          'Check the name, quantity and price.'));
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
                      final idx = currentWarehouse.items
                          .indexWhere((p) => p.id == item.id);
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
                  child: Text(tr('حفظ التعديلات', 'Save changes')),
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
                      ? tr('إدخال / زيادة مخزون: ${target.name}',
                          'Restock: ${target.name}')
                      : tr('إضافة صنف جديد (${template.vertical.label})',
                          'New item (${template.vertical.label})'),
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await _captureOrPickImage(ctx);
                    if (path != null) {
                      setModalState(() => pickedImagePath = path);
                    }
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    pickedImagePath == null
                        ? tr('تصوير / اختيار صورة', 'Take / choose photo')
                        : tr('تم إرفاق صورة', 'Photo attached'),
                  ),
                ),
                const SizedBox(height: 10),
                if (!isRestock) ...[
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: tr('اسم الصنف', 'Item name'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: codeCtrl,
                          decoration: InputDecoration(
                            labelText: tr('الكود / الباركود', 'Code / barcode'),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<UnitType>(
                          value: unit,
                          decoration: InputDecoration(
                            labelText: tr('الوحدة', 'Unit'),
                            border: const OutlineInputBorder(),
                          ),
                          items: template.allowedUnits
                              .map((u) => DropdownMenuItem(
                                  value: u, child: Text(u.label)))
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
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: isRestock
                              ? tr('الكمية المضافة (+)', 'Quantity to add (+)')
                              : tr('الكمية', 'Quantity'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: tr('سعر الكلفة', 'Cost price'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: tr('سعر المبيع', 'Sale price'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (template.requireSerialPerUnit) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: serialCtrl,
                    decoration: InputDecoration(
                      labelText: tr('IMEI / الرقم التسلسلي (اختياري)',
                          'IMEI / serial number (optional)'),
                      border: const OutlineInputBorder(),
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

                    final attrs = <String, String>{};
                    if (!isRestock) {
                      for (final entry in attrCtrls.entries) {
                        final val = entry.value.text.trim();
                        if (val.isNotEmpty) attrs[entry.key] = val;
                      }
                    } else {
                      attrs.addAll(target.attributes);
                    }

                    final incomingSerials = serialCtrl.text
                        .split(',')
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList();

                    final existingSerials = <String>{};
                    for (final wItem in currentWarehouse.items) {
                      for (final sn in wItem.serialNumbers) {
                        final norm = sn.trim().toUpperCase();
                        if (norm.isNotEmpty) existingSerials.add(norm);
                      }
                    }

                    final effectiveSellPrice =
                        price >= 0 ? price : (target?.sellPrice ?? -1);

                    final check = _stockService.validateStockEntry(
                      industryType: currentWarehouse.industryType,
                      quantity: qty,
                      sellPrice: effectiveSellPrice,
                      serialNumbers: incomingSerials,
                      existingSerialsInWarehouse: existingSerials,
                      attributes: attrs,
                    );

                    if (!check.isValid) {
                      _showSnack(check.errors.first);
                      return;
                    }
                    if (!isRestock && nameCtrl.text.trim().isEmpty) {
                      _showSnack(tr('أدخل اسم الصنف أولاً.',
                          'Enter the item name first.'));
                      return;
                    }

                    setState(() {
                      if (target != null) {
                        final idx = currentWarehouse.items
                            .indexWhere((p) => p.id == target.id);
                        final newSerials =
                            List<String>.from(target.serialNumbers)
                              ..addAll(incomingSerials);
                        final updated = target.copyWith(
                          quantity: target.quantity + qty,
                          costPrice: cost > 0 ? cost : target.costPrice,
                          sellPrice: effectiveSellPrice,
                          imageUrl: pickedImagePath ?? target.imageUrl,
                          serialNumbers: newSerials,
                        );
                        if (idx != -1) currentWarehouse.items[idx] = updated;
                        _recordMovement(
                          item: updated,
                          type: StockMovementType.stockIn,
                          delta: qty,
                          serialNumber: incomingSerials.isEmpty
                              ? null
                              : incomingSerials.first,
                          note: 'إدخال بضاعة',
                        );
                      } else {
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
                          sellPrice: effectiveSellPrice,
                          imageUrl: pickedImagePath,
                          serialNumbers: incomingSerials,
                          attributes: attrs,
                        );
                        currentWarehouse.items.add(newItem);
                        _recordMovement(
                          item: newItem,
                          type: StockMovementType.stockIn,
                          delta: qty,
                          serialNumber: incomingSerials.isEmpty
                              ? null
                              : incomingSerials.first,
                          note: 'إضافة صنف جديد',
                        );
                      }
                    });
                    await _persistAllState();
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (check.warnings.isNotEmpty) {
                      _showSnack(check.warnings.first);
                    }
                  },
                  child: Text(isRestock
                      ? tr('تأكيد الإدخال', 'Confirm restock')
                      : tr('إضافة', 'Add')),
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
              const Icon(Icons.inventory_2_outlined,
                  size: 52, color: Colors.grey),
              const SizedBox(height: 10),
              Text(
                tr('المخزن فارغ حالياً', 'The warehouse is empty'),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                tr('اضغط على "إضافة صنف" للبدء بإدخال منتجاتك.',
                    'Tap "Add item" to enter your products.'),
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
                          Text(tr(
                              'كود: ${item.code} • المتوفر: ${_formatQty(item)}',
                              'Code: ${item.code} • Available: ${_formatQty(item)}')),
                          if (attrSummary.isNotEmpty)
                            Text(
                              attrSummary,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: tr('تعديل الصنف', 'Edit item'),
                      onPressed: () => _editProductDialog(item),
                    ),
                    IconButton(
                      icon:
                          Icon(Icons.delete_outline, color: Colors.red.shade700),
                      tooltip: tr('حذف الصنف', 'Delete item'),
                      onPressed: () => _deleteProductItem(item),
                    ),
                    if (item.imageUrl != null &&
                        File(item.imageUrl!).existsSync())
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
                      onPressed:
                          item.quantity > 0 ? () => _addToCartDialog(item) : null,
                      icon: const Icon(Icons.add_shopping_cart),
                      label: Text(tr('فاتورة', 'Invoice')),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _addOrRestockDialog(existing: item),
                      icon: const Icon(Icons.add),
                      label: Text(tr('إدخال', 'Restock')),
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          tr('البيع : ${formatMoney(item.sellPrice)}',
                              'Price: ${formatMoney(item.sellPrice)}'),
                          style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant),
                        ),
                        Text(
                          tr('الإجمالي : ${formatMoney(item.totalSellValue)}',
                              'Total: ${formatMoney(item.totalSellValue)}'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurface,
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
          segments: [
            ButtonSegment(value: 0, label: Text(tr('يومي', 'Daily'))),
            ButtonSegment(value: 1, label: Text(tr('أسبوعي', 'Weekly'))),
            ButtonSegment(value: 2, label: Text(tr('شهري', 'Monthly'))),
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
                _metricRow(tr('إجمالي المبيعات', 'Total sales'),
                    formatMoney(summary['salesTotal'] ?? 0)),
                _metricRow(tr('صافي الربح التقديري', 'Estimated net profit'),
                    formatMoney(summary['netProfit'] ?? 0)),
                _metricRow(tr('المقبوض نقداً', 'Cash collected'),
                    formatMoney(summary['cashCollected'] ?? 0)),
                _metricRow(tr('ذمم / آجل مفتوحة', 'Open receivables'),
                    formatMoney(summary['openReceivables'] ?? 0)),
                _metricRow(tr('إدخال / مشتريات', 'Stock in / purchases'),
                    formatMoney(summary['purchasesTotal'] ?? 0)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          tr('الفواتير المسجلة', 'Saved invoices'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 6),
        if (wInvoices.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
                child: Text(tr('لا توجد فواتير مسجلة في هذا المخزن.',
                    'No invoices in this warehouse.'))),
          )
        else
          ...List.of(wInvoices).reversed.map((inv) {
            return Card(
              child: ListTile(
                title: Text(tr(
                    'فاتورة #${inv.invoiceNumber} • ${inv.customerOrSupplierName}',
                    'Invoice #${inv.invoiceNumber} • ${inv.customerOrSupplierName}')),
                subtitle: Text(tr(
                    '${inv.lines.length} أصناف • ${inv.paymentMethod.label}',
                    '${inv.lines.length} items • ${inv.paymentMethod.label}')),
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
          decoration: InputDecoration(
            labelText: tr('الفرع الافتراضي', 'Default branch'),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => unawaited(_persistAllState()),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _addWarehouseDialog,
          icon: const Icon(Icons.add_business),
          label: Text(tr('إضافة مخزن / نشاط جديد', 'Add warehouse / business')),
        ),
        const SizedBox(height: 12),
        ...List.generate(warehouses.length, (i) {
          final w = warehouses[i];
          return Card(
            child: ListTile(
              title: Text(w.name),
              subtitle: Text('${w.branch} • ${w.industryProfile.titleAr}'),
              trailing: i == activeWarehouseIndex
                  ? const Icon(Icons.check_circle, color: Color(0xFF1B5E20))
                  : null,
              onTap: () async {
                setState(() => activeWarehouseIndex = i);
                _syncIndustryWithActiveWarehouse();
                await _persistAllState();
              },
            ),
          );
        }),
      ],
    );
  }

  Widget _buildGoogleAccountTab() {
    final vaultId = _activeVaultId;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.account_circle, size: 36),
            title: Text(_currentUser?.email ??
                tr('غير مسجّل (وضع محلي)', 'Not signed in (local mode)')),
            subtitle: Text(_syncStatusText()),
            trailing: FilledButton(
              onPressed:
                  _currentUser == null ? _signInWithGoogle : _signOutGoogle,
              child: Text(_currentUser == null
                  ? tr('ربط', 'Link')
                  : tr('فصل', 'Unlink')),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              tr(
                  'كل حساب غوغل يملك مستودعاً مستقلاً خاصاً به. التبديل إلى حساب آخر يفتح مستودعاً جديداً فارغاً ولا ينقل بيانات الحساب السابق.',
                  'Each Google account has its own separate vault. Switching accounts opens a new empty vault and does not move the previous data.'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildMotherDeviceCard(),
        const SizedBox(height: 12),
        const SettingsCard(),
        ValueListenableBuilder<bool>(
          valueListenable: ActivationGate.isAdmin,
          builder: (context, isAdmin, _) => isAdmin
              ? Column(
                  children: [
                    const SizedBox(height: 8),
                    StreamBuilder<VaultList>(
                      stream: _motherService.watchPendingAccessRequests(
                          vaultId: vaultId),
                      builder: (context, snap) {
                        final pendingCount = snap.data?.length ?? 0;
                        return Card(
                          child: ListTile(
                            leading: Badge(
                              isLabelVisible: pendingCount > 0,
                              label: Text('$pendingCount'),
                              child: const Icon(Icons.how_to_reg),
                            ),
                            title: Text(tr('طلبات دخول الحسابات',
                                'Account access requests')),
                            subtitle: Text(tr('موافقة أو رفض من الهاتف الأم',
                                'Approve or reject from mother phone')),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => AccessRequestsAdminScreen(
                                  service: _motherService,
                                  vaultId: vaultId,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.verified_user),
                        title: Text(tr('تفعيل الأجهزة', 'Device activations')),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => const ActivationAdminScreen(),
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = IndustrySessionController.instance.profile;
    final tabs = [
      profile.stockTabLabelAr,
      profile.invoiceTabLabelAr,
      tr('المخازن والفرع', 'Warehouses & branch'),
      tr('حساب غوغل', 'Google account'),
    ];
    final rateTime = lastRateUpdatedAt == null
        ? ''
        : '${lastRateUpdatedAt!.hour.toString().padLeft(2, '0')}:${lastRateUpdatedAt!.minute.toString().padLeft(2, '0')}:${lastRateUpdatedAt!.second.toString().padLeft(2, '0')}';

    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        title: Text(tr('تيم • ${currentWarehouse.name}',
            'Team • ${currentWarehouse.name}')),
        actions: [
          if (_cartLines.isNotEmpty)
            IconButton(
              icon: Badge(
                label: Text('${_cartLines.length}'),
                child: const Icon(Icons.receipt_long),
              ),
              onPressed: _openCartCheckoutSheet,
              tooltip: tr('إتمام الفاتورة', 'Checkout'),
            ),
          IconButton(
            icon: const Icon(Icons.currency_exchange),
            onPressed: () => setState(() => showInNewSyp = !showInNewSyp),
            tooltip: tr('تبديل العملة', 'Toggle currency'),
          ),
          IconButton(
            icon: isLoadingRate
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.onPrimary,
                    ),
                  )
                : const Icon(Icons.refresh),
            onPressed: () => unawaited(_fetchExchangeRateFromSpTodayOnly()),
            tooltip: tr('تحديث سعر الصرف', 'Refresh exchange rate'),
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
                    foregroundColor: selected
                        ? colors.onPrimary
                        : colors.onPrimary.withValues(alpha: 0.7),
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
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (_cartLines.isNotEmpty) ...[
                  FloatingActionButton.extended(
                    heroTag: 'checkout_fab',
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                    onPressed: _openCartCheckoutSheet,
                    icon: const Icon(Icons.receipt_long),
                    label: Text(tr('فاتورة (${_cartLines.length})',
                        'Invoice (${_cartLines.length})')),
                  ),
                  const SizedBox(height: 8),
                ],
                FloatingActionButton.extended(
                  heroTag: 'add_item_fab',
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  onPressed: () => _addOrRestockDialog(),
                  icon: const Icon(Icons.add),
                  label: Text(tr('إضافة ${profile.itemLabelAr}',
                      'Add ${profile.itemLabelAr}')),
                ),
              ],
            )
          : null,
      body: Column(
        children: [
          _buildRemoteEditBanner(),
          _buildIndustryWorkspaceBar(),
          Container(
            width: double.infinity,
            color: colors.secondaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Chip(
                  label: Text(showInNewSyp
                      ? tr('✓ ل.س جديدة', '✓ New SYP')
                      : tr(r'✓ دولار $', r'✓ Dollar $')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${tr('العملة', 'Currency')}: ${showInNewSyp ? tr('ل.س جديدة', 'new SYP') : 'USD'} | 1\$ = $usdToNewSypRate ($rateSource)'
                    '${rateTime.isEmpty ? '' : '\n${tr('آخر تحديث', 'Updated')}: $rateTime'}',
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
            color: colors.surface,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                    child: Text(
                        tr('قيمة المخزون الحالي', 'Current stock value'))),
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
    );
  }
}

class AccessRequestsAdminScreen extends StatelessWidget {
  final MotherDeviceService service;
  final String vaultId;
  const AccessRequestsAdminScreen({
    super.key,
    required this.service,
    required this.vaultId,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('طلبات دخول الحسابات', 'Account access requests')),
      ),
      body: StreamBuilder<VaultList>(
        stream: service.watchAllAccessRequests(vaultId: vaultId),
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
                child: Text(tr('تعذر التحميل.', 'Could not load.')));
          }
          final requests = snap.data ?? const <VaultMap>[];
          if (requests.isEmpty) {
            return Center(
              child: Text(tr('لا توجد طلبات دخول حالياً.',
                  'No access requests at the moment.')),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: requests.length,
            itemBuilder: (context, i) {
              final req = requests[i];
              final reqId = (req['id'] ?? '').toString();
              final email = (req['requesterEmail'] ?? '').toString();
              final uid = (req['requesterUid'] ?? '').toString();
              final deviceId = (req['deviceId'] ?? '').toString();
              final status = (req['status'] ?? 'pending').toString();

              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        email.isEmpty ? uid : email,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 4),
                      Text('UID: $uid'),
                      Text('${tr('الجهاز', 'Device')}: $deviceId'),
                      Text('${tr('الحالة', 'Status')}: $status'),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: status == 'approved'
                                ? null
                                : () => service.reviewAccessRequest(
                                      vaultId: vaultId,
                                      requestId: reqId,
                                      approve: true,
                                    ),
                            icon: const Icon(Icons.check),
                            label: Text(tr('اعتماد', 'Approve')),
                          ),
                          OutlinedButton.icon(
                            onPressed: status == 'rejected'
                                ? null
                                : () => service.reviewAccessRequest(
                                      vaultId: vaultId,
                                      requestId: reqId,
                                      approve: false,
                                    ),
                            icon: const Icon(Icons.close),
                            label: Text(tr('رفض', 'Reject')),
                          ),
                          IconButton(
                            onPressed: () => service.deleteAccessRequest(
                              vaultId: vaultId,
                              requestId: reqId,
                            ),
                            icon: Icon(Icons.delete_outline,
                                color: Colors.red.shade700),
                            tooltip: tr('حذف الطلب', 'Delete request'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _PinDialog extends StatefulWidget {
  final bool confirm;
  const _PinDialog({required this.confirm});

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _pin.text.trim();
    if (!PinHasher.isValid(pin)) {
      setState(() => _error =
          tr('أدخل من 6 إلى 12 رقماً (0-9).', 'Enter 6 to 12 digits (0-9).'));
    } else if (widget.confirm && pin != _again.text.trim()) {
      setState(
          () => _error = tr('الرمزان غير متطابقين.', 'PINs do not match.'));
    } else {
      Navigator.pop(context, pin);
    }
  }

  Widget _field(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      obscureText: true,
      keyboardType: TextInputType.number,
      maxLength: 12,
      decoration: InputDecoration(labelText: label),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('رمز الحماية', 'Security PIN')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_pin, tr('الرمز', 'PIN')),
            if (widget.confirm) _field(_again, tr('تأكيد الرمز', 'Confirm PIN')),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('إلغاء', 'Cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(tr('متابعة', 'Continue'))),
      ],
    );
  }
}

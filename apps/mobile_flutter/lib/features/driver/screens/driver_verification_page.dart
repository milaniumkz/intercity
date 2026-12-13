import 'dart:async';
import '../../../core/utils/driver_access.dart';
import '../../referral/widgets/driver_tax_notice.dart';
import '../../referral/widgets/tax_status_panel.dart';
import '../../../core/utils/driver_fio.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/api/api_client.dart';
import '../../../core/services/vehicle_catalog_service.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/app_mode_manager.dart';
import '../../../core/utils/error_message_ru.dart';
import '../../../core/utils/navigation_back.dart';
import '../../../core/utils/route_query.dart';
import '../../../core/widgets/ic_premium.dart';
import 'driver_doc_web_file_picker_stub.dart'
    if (dart.library.html) 'driver_doc_web_file_picker_html.dart';

class DriverVerificationPage extends StatefulWidget {
  const DriverVerificationPage({super.key, this.routeStage, this.apiClient});
  final ApiClient? apiClient;

  final String? routeStage;

  @override
  State<DriverVerificationPage> createState() => _DriverVerificationPageState();
}

class _DriverVerificationPageState extends State<DriverVerificationPage>
    with WidgetsBindingObserver {
  Timer? _approvalTimer;
  bool _approvedDriver = false, _checkingApproval = false;
  late final _api = widget.apiClient ?? ApiClient();
  final _docTypeCtrl = TextEditingController(text: 'selfie');
  final _carBrandCtrl = TextEditingController();
  final _carModelCtrl = TextEditingController();
  final _carNumberCtrl = TextEditingController();
  final _driverFioCtrl = TextEditingController();
  bool _needsDriverFio = false;
  String _message = '';
  String _taxCountry = 'KZ';
  bool _taxSaved = false;
  bool _taxIntegrationPaused = true;
  bool _profileLoaded = false;
  String? _profileError;
  String _savedCar = '', _savedPlate = '';
  bool get _hasSavedVehicle => _savedCar.isNotEmpty && _savedPlate.isNotEmpty;
  bool _loading = false;
  String? _docUploadingType;
  final Set<String> _uploadedDocTypes = {};
  static const _requiredDocumentTypes = {
    'passport',
    'driverLicense',
    'techPassportFront'
  };
  int get _uploadedRequiredCount =>
      _requiredDocumentTypes.where(_uploadedDocTypes.contains).length;
  double get _documentUploadProgress =>
      _uploadedRequiredCount / _requiredDocumentTypes.length;

  String? _boardStageOverride;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _approvalTimer =
        Timer.periodic(const Duration(seconds: 8), (_) => _refreshApproval());
    _refreshApproval();
    _loadDriverDocs();
    _loadTaxStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _approvalTimer?.cancel();
    _docTypeCtrl.dispose();
    _carBrandCtrl.dispose();
    _carModelCtrl.dispose();
    _carNumberCtrl.dispose();
    _driverFioCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshApproval());
  }

  Future<void> _refreshApproval() async {
    if (!mounted ||
        _checkingApproval ||
        _loading ||
        _docUploadingType != null) {
      return;
    }
    _checkingApproval = true;
    try {
      final r = await _api.get('/driver/profile');
      if (!mounted) return;
      final p = r.data;
      if (p is Map && isApprovedDriverStatus(p['status']?.toString())) {
        setState(() => _approvedDriver = true);
      } else if (_approvedDriver) {
        setState(() => _approvedDriver = false);
      }
    } catch (_) {
      /* Temporary network failure must not erase the completed registration. */
    } finally {
      _checkingApproval = false;
    }
  }

  Future<void> _loadTaxStatus() async {
    try {
      final response = await _api.get('/tax/me');
      if (mounted) {
        setState(() => _taxIntegrationPaused =
            response.data['driverTaxIntegrationPaused'] == true);
      }
      final profile = response.data['profile'];
      if (mounted &&
          profile is Map &&
          profile['status'] != 'REJECTED' &&
          (profile['kind'] == 'INDIVIDUAL' ||
              (profile['activities'] as List? ?? []).contains('49320'))) {
        setState(() => _taxSaved = true);
      }
    } catch (_) {/* Form remains available for a new declaration. */}
  }

  Future<void> _loadDriverDocs() async {
    if (_profileError != null) setState(() => _profileError = null);
    try {
      Map data = const {};
      try {
        final res = await _api.get('/driver/profile');
        if (res.data is Map) data = res.data as Map;
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
      }
      String? accountName;
      if (data.isEmpty) {
        final me = await _api.get('/auth/me');
        accountName = me.data is Map ? (me.data['name'] ?? '').toString() : '';
      }
      if (!mounted) return;
      setState(() {
        _profileLoaded = true;
        if ((data['status'] ?? '').toString().toUpperCase() == 'PENDING' &&
            ['passportUrl', 'driverLicenseUrl', 'techPassportFrontUrl']
                .every((field) => (data[field] ?? '').toString().isNotEmpty)) {
          _message = 'Анкета водителя на проверке.';
        }
        _needsDriverFio = accountName != null && !hasFullDriverFio(accountName);
        if (_needsDriverFio && _driverFioCtrl.text.isEmpty) {
          _driverFioCtrl.text = accountName!;
        }
        _savedCar = (data['carModel'] ?? '').toString().trim();
        _savedPlate = (data['carNumber'] ?? '').toString().trim();
        const documentFields = {
          'selfie': 'selfieUrl',
          'passport': 'passportUrl',
          'driverLicense': 'driverLicenseUrl',
          'techPassportFront': 'techPassportFrontUrl',
        };
        for (final entry in documentFields.entries) {
          if ((data[entry.value] ?? '').toString().isNotEmpty) {
            _uploadedDocTypes.add(entry.key);
          }
        }
      });
    } catch (error) {
      if (mounted) setState(() => _profileError = errorMessageRu(error));
    }
  }

  Future<void> _pickAndUploadDoc(String docType) async {
    if (kIsWeb) {
      await _pickAndUploadDocFile(docType);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Загрузить документ',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: const Icon(Icons.photo_camera_rounded,
                      color: AppTheme.primaryColor),
                  title: const Text('Сделать фото'),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndUploadDocFromSource(docType, ImageSource.camera);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.photo_library_rounded,
                      color: AppTheme.primaryColor),
                  title: const Text('Выбрать из галереи'),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndUploadDocFromSource(docType, ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickAndUploadDocFromSource(
    String docType,
    ImageSource source,
  ) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 82,
        maxWidth: 1800,
      );
      if (picked == null) return;

      await _uploadDocBytes(
        docType: docType,
        bytes: await picked.readAsBytes(),
        fileName: picked.name.isNotEmpty
            ? picked.name
            : '${docType}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    }
  }

  Future<void> _pickAndUploadDocFile(String docType) async {
    try {
      final file = await pickDriverDocFileWeb();
      if (file == null || file.bytes.isEmpty) return;

      await _uploadDocBytes(
        docType: docType,
        bytes: file.bytes,
        fileName: file.name.trim().isNotEmpty
            ? file.name
            : '${docType}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    }
  }

  Future<void> _uploadDocBytes({
    required String docType,
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      setState(() {
        _loading = true;
        _docUploadingType = docType;
        _message = '';
      });

      await _api.post(
        '/driver/docs/upload',
        data: FormData.fromMap({
          'docType': docType,
          'file': MultipartFile.fromBytes(bytes, filename: fileName),
        }),
        options: Options(contentType: 'multipart/form-data'),
      );
      if (!mounted) return;
      setState(() {
        _uploadedDocTypes.add(docType);
        _docTypeCtrl.text = docType;
        _message = 'Документ загружен. Можно загрузить следующий.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _docUploadingType = null;
        });
      }
    }
  }

  Future<void> _complete() async {
    const requiredDocs = {'passport', 'driverLicense', 'techPassportFront'};
    final missingDocs = requiredDocs.difference(_uploadedDocTypes);
    if (missingDocs.isNotEmpty) {
      setState(() => _message = 'Загрузите все документы перед отправкой.');
      return;
    }
    setState(() => _loading = true);
    try {
      await _api.post('/driver/docs/complete', data: {});
      await AppModeManager.rememberPassengerMode();
      if (!mounted) return;
      const message = 'Документы отправлены на ручную проверку.';
      setState(() => _message = message);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text(message),
          duration: Duration(seconds: 3),
        ));
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (!mounted) return;
      context.go('/order');
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showProfileValidation(String message) {
    setState(() => _message = message);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveDriverProfileAndContinue() async {
    final carModel = _savedCar.isNotEmpty
        ? _savedCar
        : '${_carBrandCtrl.text.trim()} ${_carModelCtrl.text.trim()}'.trim();
    final carNumber =
        _savedPlate.isNotEmpty ? _savedPlate : _carNumberCtrl.text.trim();
    if (!_taxIntegrationPaused && _taxCountry == 'KZ' && !_taxSaved) {
      _showProfileValidation('Сначала сохраните налоговый статус.');
      return;
    }
    if (_needsDriverFio && !hasFullDriverFio(_driverFioCtrl.text)) {
      _showProfileValidation(driverFioRequired);
      return;
    }
    if (carModel.isEmpty || carNumber.isEmpty) {
      _showProfileValidation('Укажите автомобиль и гос. номер.');
      return;
    }
    setState(() => _loading = true);
    try {
      await _api.post('/driver/profile', data: {
        if (_needsDriverFio) 'fullName': _driverFioCtrl.text.trim(),
        'taxCountry': _taxCountry,
        'carModel': carModel,
        'carNumber': carNumber,
        'acceptCityFixed': true,
        'acceptCityAuction': true,
        'acceptIntercity': true,
        'acceptDelivery': false,
        'acceptCargo': false,
      });
      if (!mounted) return;
      setState(() => _message = 'Анкета водителя сохранена');
      _goVerificationBoard('driver_docs');
    } catch (e) {
      if (!mounted) return;
      _showProfileValidation(errorMessageRu(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _goVerificationBoard(String marker) {
    final dark = routeHas(context, 'dark=1') ? '?dark=1' : '';
    setState(() => _boardStageOverride = marker);
    final stage = marker.replaceFirst('driver_', '');
    context.go('/driver/verification/$stage$dark');
  }

  @override
  Widget build(BuildContext context) {
    if (_approvedDriver) {
      return Scaffold(
          appBar: AppBar(title: const Text('Профиль водителя')),
          body: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.verified_user,
                            color: Colors.green, size: 72),
                        const SizedBox(height: 20),
                        const Text(
                            'Вы зарегистрированы как водитель. Анкета одобрена.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 12),
                        const Text(
                            'Повторная регистрация не нужна. Можно перейти в режим водителя.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                            onPressed: () async {
                              await AppModeManager.rememberDriverMode();
                              if (context.mounted) context.go('/driver/home');
                            },
                            icon: const Icon(Icons.directions_car),
                            label: const Text('Перейти в режим водителя'))
                      ])))));
    }
    if (!_profileLoaded) {
      return Scaffold(
        body: Center(
          child: _profileError == null
              ? const CircularProgressIndicator()
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_profileError!),
                  TextButton(
                      onPressed: _loadDriverDocs,
                      child: const Text('Повторить')),
                ]),
        ),
      );
    }
    if (_hasSavedVehicle || _boardStageOverride == 'driver_docs') {
      return _boardDriverDocsScreen();
    }
    return _boardDriverCarScreen();
  }

  Widget _boardDriverCarScreen() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _boardTopBack(),
                const SizedBox(height: 20),
                Text(
                  'Информация\nоб автомобиле',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Укажите данные вашего автомобиля',
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 18),
                _boardProgress(0),
                const SizedBox(height: 22),
                if (_needsDriverFio)
                  _boardInput('Фамилия, имя, отчество',
                      controller: _driverFioCtrl),
                if (_savedCar.isEmpty) ...[
                  _boardInput('Марка',
                      controller: _carBrandCtrl,
                      onTap: _pickVehicleMake,
                      trailing: Icons.chevron_right_rounded),
                  _boardInput('Модель',
                      controller: _carModelCtrl,
                      onTap: _pickVehicleModel,
                      trailing: Icons.chevron_right_rounded),
                ],
                if (_savedPlate.isEmpty)
                  _boardInput('Гос. номер',
                      controller: _carNumberCtrl,
                      trailing: Icons.chevron_right_rounded),
                const SizedBox(height: 16),
                if (_taxIntegrationPaused) const DriverTaxNotice(),
                if (!_taxIntegrationPaused)
                  DropdownButtonFormField<String>(
                      initialValue: _taxCountry,
                      decoration: const InputDecoration(
                          labelText: 'Страна налогового статуса'),
                      items: const [
                        DropdownMenuItem(value: 'KZ', child: Text('Казахстан')),
                        DropdownMenuItem(value: 'RU', child: Text('Россия'))
                      ],
                      onChanged: (value) =>
                          setState(() => _taxCountry = value ?? 'KZ')),
                if (!_taxIntegrationPaused && _taxCountry == 'KZ')
                  TaxStatusPanel(
                      driver: true,
                      onSaved: () => setState(() => _taxSaved = true)),
                if (!_taxIntegrationPaused && _taxCountry == 'RU')
                  const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                          'Казахстанские социальные удержания не применяются к российскому налоговому статусу.')),
                if (_message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ICPremiumInfoBanner(text: _message),
                ],
                const SizedBox(height: 18),
                ICGradientButton(
                  label: 'Далее',
                  icon: Icons.arrow_forward_rounded,
                  loading: _loading,
                  onPressed: _loading ? null : _saveDriverProfileAndContinue,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _boardDriverDocsScreen() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppTheme.darkBackground : AppTheme.lightBackground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          children: [
            _boardTopBack(),
            const SizedBox(height: 20),
            Text(
              'Документы и проверка',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Загрузите документы для проверки',
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 18),
            _boardProgress(1),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(
                  colors: [AppTheme.secondaryColor, AppTheme.primaryColor],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.primaryColor.withValues(alpha: 0.22),
                    blurRadius: 18,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Загрузка документов',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Прогресс загрузки обязательных документов',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            minHeight: 5,
                            value: _documentUploadProgress,
                            color: Colors.white,
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    '${(_documentUploadProgress * 100).round()}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Необходимые документы',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            _boardDocRow(
              'Удостоверение личности / паспорт',
              _uploadedDocTypes.contains('passport')
                  ? 'Загружен'
                  : 'Нужно загрузить',
              _uploadedDocTypes.contains('passport'),
              Icons.badge_rounded,
              docType: 'passport',
            ),
            _boardDocRow(
              'Водительское удостоверение РК',
              _uploadedDocTypes.contains('driverLicense')
                  ? 'Загружен'
                  : 'Нужно загрузить',
              _uploadedDocTypes.contains('driverLicense'),
              Icons.credit_card_rounded,
              docType: 'driverLicense',
            ),
            _boardDocRow(
              'Техпаспорт автомобиля',
              _uploadedDocTypes.contains('techPassportFront')
                  ? 'Загружен'
                  : 'Нужно загрузить',
              _uploadedDocTypes.contains('techPassportFront'),
              Icons.car_repair_rounded,
              docType: 'techPassportFront',
            ),
            const SizedBox(height: 12),
            if (_loading) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: const LinearProgressIndicator(minHeight: 4),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppTheme.primaryColor.withValues(alpha: 0.10),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified_user_outlined,
                      color: AppTheme.primaryColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Проверка занимает до 24 часов',
                      style: TextStyle(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loading
                        ? null
                        : () => _pickAndUploadDoc(_docTypeCtrl.text),
                    icon: const Icon(Icons.cloud_upload_rounded),
                    label: const Text('Загрузить выбранный'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ICGradientButton(
                    label: 'Отправить',
                    onPressed: _loading ? null : _complete,
                  ),
                ),
              ],
            ),
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 10),
              ICPremiumInfoBanner(text: _message),
            ],
          ],
        ),
      ),
    );
  }

  Widget _boardDocRow(
    String title,
    String status,
    bool done,
    IconData icon, {
    required String docType,
  }) {
    final theme = Theme.of(context);
    final selected = _docTypeCtrl.text == docType;
    final uploading = _docUploadingType == docType;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _loading
          ? null
          : () {
              setState(() => _docTypeCtrl.text = docType);
              _pickAndUploadDoc(docType);
            },
      child: Container(
        height: 56,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryColor.withValues(alpha: 0.08)
              : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppTheme.primaryColor
                : AppTheme.primaryColor.withValues(alpha: 0.10),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppTheme.primaryColor, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            if (uploading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Text(
                done ? 'Загружен' : status,
                style: TextStyle(
                  color:
                      done ? Colors.green : theme.colorScheme.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            const SizedBox(width: 6),
            Icon(
              done ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              color: done ? Colors.green : AppTheme.primaryColor,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }

  Widget _boardTopBack() {
    return InkWell(
      onTap: () => goBackOr(context, fallback: '/driver/home'),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 14,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child:
            const Icon(Icons.arrow_back_rounded, color: AppTheme.primaryColor),
      ),
    );
  }

  Widget _boardProgress(int activeIndex) {
    return Row(
      children: List.generate(2, (index) {
        final active = index <= activeIndex;
        return Expanded(
          child: Container(
            height: 4,
            margin: EdgeInsets.only(right: index == 1 ? 0 : 8),
            decoration: BoxDecoration(
              color: active
                  ? AppTheme.primaryColor
                  : AppTheme.primaryColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        );
      }),
    );
  }

  Widget _boardInput(
    String label, {
    required TextEditingController controller,
    IconData? icon,
    IconData? trailing,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        maxLines: 1,
        readOnly: onTap != null,
        onTap: onTap,
        style: TextStyle(
          color: theme.colorScheme.onSurface,
          fontWeight: FontWeight.w800,
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
          prefixIcon:
              Icon(icon ?? Icons.edit_rounded, color: AppTheme.primaryColor),
          suffixIcon: trailing == null
              ? null
              : Icon(trailing, color: AppTheme.primaryColor),
          filled: true,
          fillColor:
              theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.36),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(
              color: theme.colorScheme.outline.withValues(alpha: 0.5),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: const BorderSide(
              color: AppTheme.primaryColor,
              width: 1.2,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickBoardValue({
    required String title,
    required TextEditingController controller,
    required List<String> values,
  }) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            children: [
              Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              for (final value in values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    value,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  trailing: controller.text == value
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.primaryColor,
                        )
                      : null,
                  onTap: () => Navigator.pop(context, value),
                ),
            ],
          ),
        );
      },
    );
    if (selected == null || !mounted) return;
    setState(() {
      controller.text = selected;
      _message = '$title: $selected';
    });
  }

  Future<void> _pickVehicleMake() async {
    setState(() => _message = 'Загружаем марки...');
    try {
      final makes = await VehicleCatalogService.instance.getMakes();
      if (!mounted) return;
      final values = makes
          .map((item) => (item['name'] ?? '').toString().trim())
          .where((item) => item.isNotEmpty)
          .toList();
      if (values.isEmpty) {
        setState(() => _message = 'Марки авто временно недоступны.');
        return;
      }
      final previousMake = _carBrandCtrl.text;
      await _pickBoardValue(
        title: 'Марка',
        controller: _carBrandCtrl,
        values: values,
      );
      if (!mounted) return;
      if (_carBrandCtrl.text != previousMake) {
        setState(() => _carModelCtrl.clear());
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    }
  }

  Future<void> _pickVehicleModel() async {
    final make = _carBrandCtrl.text.trim();
    if (make.isEmpty) {
      setState(() => _message = 'Сначала выберите марку авто.');
      return;
    }
    setState(() => _message = 'Загружаем модели...');
    try {
      final values =
          await VehicleCatalogService.instance.getModelsForMake(make);
      if (!mounted) return;
      if (values.isEmpty) {
        setState(() => _message = 'Для этой марки модели пока не найдены.');
        return;
      }
      await _pickBoardValue(
        title: 'Модель',
        controller: _carModelCtrl,
        values: values,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = errorMessageRu(e));
    }
  }
}

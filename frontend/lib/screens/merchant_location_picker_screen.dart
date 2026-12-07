import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import '../core/design_system/design_system.dart';
import '../services/merchant_places_service.dart';

class MerchantLocationPickerScreen extends StatefulWidget {
  final MerchantLocation? initial;
  const MerchantLocationPickerScreen({super.key, this.initial});
  @override
  State<MerchantLocationPickerScreen> createState() =>
      _MerchantLocationPickerScreenState();
}

class _MerchantLocationPickerScreenState
    extends State<MerchantLocationPickerScreen> {
  final _search = TextEditingController();
  final _places = MerchantPlacesService();
  GoogleMapController? _map;
  late LatLng _center;
  bool _selected = false,
      _moving = false,
      _loading = false,
      _interacted = false;
  String? _error, _address;
  List<MerchantPlace> _results = [];
  Timer? _debounce;
  int _generation = 0;
  bool _preparing = true;
  bool _mapReady = false;
  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _center = initial == null
        ? const LatLng(32.0, 44.34)
        : LatLng(initial.latitude, initial.longitude);
    _selected = initial != null;
    _prepare();
  }

  Future<void> _prepare() async {
    var ready = false;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb) {
        const channel = MethodChannel('com.whizz.merchants/maps');
        ready = await channel.invokeMethod<bool>('isConfigured') == true;
      } else {
        if (!dotenv.isInitialized) await dotenv.load(fileName: '.env');
        ready = dotenv.env['GOOGLE_MAPS_API_KEY']?.trim().isNotEmpty == true;
      }
    } catch (_) {
      // The map cannot be created until the platform has its configuration.
    }
    if (!mounted) return;

    MerchantLocation? current;
    String? locationError;
    if (ready && widget.initial == null) {
      try {
        current = await MerchantLocation.currentDevice();
      } on FormatException catch (error) {
        locationError = error.message;
      } catch (_) {
        locationError =
            'تعذّر تحديد موقع جهازك. يمكنك اختيار موقع الفرع على الخريطة.';
      }
    }
    if (!mounted) return;
    setState(() {
      _mapReady = ready;
      _preparing = false;
      _error = locationError;
      if (current != null) {
        _center = LatLng(current.latitude, current.longitude);
        _selected = true;
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _search.dispose();
    _places.dispose();
    _map?.dispose();
    super.dispose();
  }

  void _query(String text) {
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _results = [];
      _error = null;
      _loading = false;
    });
    if (text.trim().length < 3) return;
    _debounce = Timer(const Duration(milliseconds: 500), () async {
      if (!mounted) return;
      setState(() => _loading = true);
      try {
        final results = await _places.search(text);
        if (mounted && generation == _generation)
          setState(() {
            _results = results;
            _loading = false;
            if (results.isEmpty)
              _error = 'لا توجد نتائج. جرّب اسم شارع أو معلم قريب.';
          });
      } catch (e) {
        if (mounted && generation == _generation)
          setState(() {
            _loading = false;
            _error = e.toString().replaceFirst('Exception: ', '');
          });
      }
    });
  }

  Future<void> _choose(MerchantPlace place) async {
    _debounce?.cancel();
    final generation = ++_generation;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _results = [];
      _error = null;
    });
    try {
      final point = await _places.details(place.id);
      if (!mounted || generation != _generation) return;
      _search.text = place.label;
      setState(() {
        _address = point.address;
        _selected = true;
        _center = LatLng(point.latitude, point.longitude);
      });
      await _map?.animateCamera(CameraUpdate.newLatLngZoom(_center, 17));
    } catch (e) {
      if (mounted && generation == _generation)
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _current() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final point = await MerchantLocation.currentDevice();
      if (!mounted) return;
      setState(() {
        _selected = true;
        _address = null;
        _center = LatLng(point.latitude, point.longitude);
      });
      await _map?.animateCamera(CameraUpdate.newLatLngZoom(_center, 17));
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذّر تحديد موقع جهازك. يمكنك اختيار موقع الفرع على الخريطة.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fieldBorder = OutlineInputBorder(
      borderRadius: AppDimensions.borderRadiusXLValue,
      borderSide: BorderSide(color: WhizzColors.borderPrimary),
    );
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F6FA),
        appBar: AppBar(
          title: const Text('موقع النشاط على الخريطة'),
          centerTitle: true,
          backgroundColor: WhizzColors.surface,
          foregroundColor: WhizzColors.secondary,
          surfaceTintColor: Colors.transparent,
        ),
        body: _preparing
            ? const Center(child: CircularProgressIndicator())
            : !_mapReady
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'الخريطة غير متاحة في هذه النسخة. يمكنك العودة واستخدام «موقعي الحالي».',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: TextField(
                          controller: _search,
                          onChanged: _query,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (value) {
                            FocusManager.instance.primaryFocus?.unfocus();
                            _query(value);
                          },
                          onTapOutside: (_) =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          decoration: InputDecoration(
                            hintText: 'ابحث عن عنوان أو معلم في العراق',
                            prefixIcon: const Icon(Icons.search,
                                color: WhizzColors.secondary),
                            suffixIcon: _loading
                                ? const Padding(
                                    padding: EdgeInsets.all(14),
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : _search.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'مسح البحث',
                                        icon: const Icon(Icons.close),
                                        onPressed: () {
                                          _search.clear();
                                          _query('');
                                        },
                                      ),
                            filled: true,
                            fillColor: WhizzColors.surface,
                            border: fieldBorder,
                            enabledBorder: fieldBorder,
                            focusedBorder: fieldBorder.copyWith(
                              borderSide: const BorderSide(
                                  color: WhizzColors.secondary, width: 1.5),
                            ),
                          ),
                        ),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(
                            _error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error),
                          ),
                        ),
                      if (_results.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * .22,
                          ),
                          child: ListView(
                            shrinkWrap: true,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding:
                                const EdgeInsets.only(bottom: AppSpacing.xs),
                            children: [
                              for (final place in _results)
                                ListTile(
                                  leading: const Icon(Icons.place_outlined,
                                      color: WhizzColors.secondary),
                                  title: Text(place.label),
                                  subtitle:
                                      place.subtitle?.isNotEmpty == true &&
                                              place.subtitle != place.label
                                          ? Text(place.subtitle!)
                                          : null,
                                  onTap: () => _choose(place),
                                ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md),
                          child: ClipRRect(
                            borderRadius: AppDimensions.borderRadiusXLValue,
                            child: Stack(
                              children: [
                                Listener(
                                  onPointerDown: (_) {
                                    FocusManager.instance.primaryFocus
                                        ?.unfocus();
                                    _interacted = true;
                                    _address = null;
                                  },
                                  child: GoogleMap(
                                    initialCameraPosition: CameraPosition(
                                      target: _center,
                                      zoom: _selected ? 17 : 12,
                                    ),
                                    onMapCreated: (controller) =>
                                        _map = controller,
                                    tiltGesturesEnabled: false,
                                    zoomControlsEnabled: false,
                                    myLocationButtonEnabled: false,
                                    mapToolbarEnabled: false,
                                    onCameraMoveStarted: () =>
                                        setState(() => _moving = true),
                                    onCameraMove: (camera) =>
                                        _center = camera.target,
                                    onCameraIdle: () => setState(() {
                                      _moving = false;
                                      if (_interacted) _selected = true;
                                      _interacted = false;
                                    }),
                                    onTap: (point) {
                                      setState(() {
                                        _center = point;
                                        _selected = true;
                                        _address = null;
                                      });
                                      _map?.animateCamera(
                                          CameraUpdate.newLatLng(point));
                                    },
                                  ),
                                ),
                                const IgnorePointer(
                                  child: Center(
                                    child: Padding(
                                      padding: EdgeInsets.only(bottom: 42),
                                      child: Icon(Icons.location_pin,
                                          size: 48, color: Colors.red),
                                    ),
                                  ),
                                ),
                                PositionedDirectional(
                                  top: AppSpacing.sm,
                                  end: AppSpacing.sm,
                                  child: Material(
                                    elevation: 2,
                                    shadowColor: WhizzColors.secondary
                                        .withValues(alpha: 0.24),
                                    color: WhizzColors.surface,
                                    shape: const StadiumBorder(),
                                    child: Column(
                                      children: [
                                        IconButton(
                                          tooltip: 'تكبير',
                                          onPressed: () => _map?.animateCamera(
                                              CameraUpdate.zoomIn()),
                                          icon: const Icon(Icons.add,
                                              color: WhizzColors.secondary),
                                        ),
                                        IconButton(
                                          tooltip: 'تصغير',
                                          onPressed: () => _map?.animateCamera(
                                              CameraUpdate.zoomOut()),
                                          icon: const Icon(Icons.remove,
                                              color: WhizzColors.secondary),
                                        ),
                                        IconButton(
                                          tooltip: 'موقعي الحالي',
                                          onPressed: _loading ? null : _current,
                                          icon: const Icon(Icons.my_location),
                                          color: WhizzColors.secondary,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (MediaQuery.viewInsetsOf(context).bottom == 0)
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'ضع الدبوس عند مدخل النشاط أو انقر على الموقع.',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.bodyMedium.copyWith(
                                    color: WhizzColors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    shape: const StadiumBorder(),
                                    minimumSize: const Size(0,
                                        AppDimensions.touchTargetComfortable),
                                    backgroundColor: WhizzColors.primary,
                                    foregroundColor: WhizzColors.secondary,
                                  ),
                                  onPressed: !_selected || _moving || _loading
                                      ? null
                                      : () => Navigator.pop(
                                            context,
                                            MerchantLocation(
                                              _center.latitude,
                                              _center.longitude,
                                              address: _address,
                                            ),
                                          ),
                                  icon: const Icon(Icons.check),
                                  label: const Text('اعتماد هذا الموقع'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}

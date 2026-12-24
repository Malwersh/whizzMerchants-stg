import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

const _maxBytes = 3 * 1024 * 1024;
const _navy = Color(0xFF0B2C50);
const _yellow = Color(0xFFFFC525);
const _surface = Color(0xFFEDF3FA);
const _line = Color(0xFFD8E2EE);

class MerchantOfferCoverChoice {
  const MerchantOfferCoverChoice(this.source,
      {this.url, this.label, this.path, this.originalPath, this.crop});

  factory MerchantOfferCoverChoice.restore(
      Object? value, Object? localPath, String? publishedUrl) {
    if (value is Map) {
      return MerchantOfferCoverChoice(
        value['source'] as String,
        url: value['url'] as String?,
        label: value['label'] as String?,
        path: value['path'] as String?,
        originalPath: value['originalPath'] as String?,
        crop: (value['crop'] as List?)
            ?.cast<num>()
            .map((n) => n.toDouble())
            .toList(),
      );
    }
    if (localPath is String && File(localPath).existsSync()) {
      return MerchantOfferCoverChoice('file', path: localPath);
    }
    return publishedUrl == null
        ? const MerchantOfferCoverChoice('automatic')
        : MerchantOfferCoverChoice('saved', url: publishedUrl);
  }

  final String source;
  final String? url;
  final String? label;
  final String? path;
  final String? originalPath;
  final List<double>? crop;

  Map<String, dynamic> toJson() => {
        'source': source,
        if (url != null) 'url': url,
        if (label != null) 'label': label,
        if (path != null) 'path': path,
        if (originalPath != null) 'originalPath': originalPath,
        if (crop != null) 'crop': crop,
      };
}

typedef MerchantOfferMenuPhoto = ({String label, String url});

String? merchantOfferImageUrl(String? value) {
  final url = value?.trim();
  if (url == null || url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final signed = uri.queryParameters.keys.map((key) => key.toLowerCase());
  return signed.any((key) =>
          key.startsWith('x-amz-') ||
          key.startsWith('x-goog-') ||
          const {'expires', 'signature', 'policy', 'token', 'key-pair-id'}
              .contains(key))
      ? null
      : url;
}

class MerchantOfferCover extends StatefulWidget {
  const MerchantOfferCover({
    super.key,
    required this.choice,
    required this.automaticPhoto,
    required this.menu,
    required this.enabled,
    this.menuLoading = false,
    this.menuLoadFailed = false,
    this.onReloadMenu,
    required this.onChanged,
  });

  final MerchantOfferCoverChoice choice;
  final MerchantOfferMenuPhoto? automaticPhoto;
  final List<MerchantOfferMenuPhoto> menu;
  final bool enabled;
  final bool menuLoading;
  final bool menuLoadFailed;
  final VoidCallback? onReloadMenu;
  final ValueChanged<MerchantOfferCoverChoice> onChanged;

  @override
  State<MerchantOfferCover> createState() => _MerchantOfferCoverState();
}

class _MerchantOfferCoverState extends State<MerchantOfferCover> {
  bool _busy = false;
  String? _error;

  String? get _url => widget.choice.source == 'automatic'
      ? widget.automaticPhoto?.url
      : widget.choice.url;

  Future<T?> _present<T>(String title, Widget child) {
    Widget body(BuildContext context) => Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  child,
                ],
              ),
            ),
          ),
        );

    if (MediaQuery.sizeOf(context).width >= 600) {
      return showDialog<T>(
          context: context,
          builder: (context) => Dialog(
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: body(context),
                ),
              ));
    }
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: body,
    );
  }

  Future<void> _change(
      Future<MerchantOfferCoverChoice?> Function() action) async {
    if (_busy || !widget.enabled) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await action();
      if (mounted && widget.enabled && result != null) widget.onChanged(result);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذّر فتح الصورة. تحقق من الإذن أو الاتصال ثم أعد المحاولة.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<MerchantOfferCoverChoice?> _choose() async {
    final source = await _present<String>(
        'اختيار صورة العرض',
        Builder(
          builder: (context) => Column(
            children: [
              for (final (id, icon, title) in const [
                ('file', Icons.upload_outlined, 'رفع صورة من الجهاز'),
                ('menu', Icons.restaurant_menu, 'اختيار من المنيو'),
                ('automatic', Icons.auto_awesome_outlined, 'تلقائي'),
              ])
                ListTile(
                  leading: Icon(icon, color: _navy),
                  title: Text(title),
                  trailing: const Icon(Icons.chevron_right,
                      textDirection: TextDirection.ltr),
                  onTap: () => Navigator.pop(context, id),
                ),
            ],
          ),
        ));
    if (!mounted || source == null) return null;
    switch (source) {
      case 'file':
        final picked =
            await ImagePicker().pickImage(source: ImageSource.gallery);
        if (picked == null) return null;
        if (await picked.length() > _maxBytes)
          throw const FormatException('الحد الأقصى للصورة ٣ م.ب.');
        final bytes = await picked.readAsBytes();
        final checked = await compute(_validateFile, bytes);
        return MerchantOfferCoverChoice('file',
            path: await _store(checked.bytes, checked.extension));
      case 'menu':
        if (widget.menuLoading) {
          throw const FormatException(
              'جارٍ تحميل المنيو المنشور. أعد الاختيار بعد لحظات.');
        }
        if (widget.menuLoadFailed) {
          widget.onReloadMenu?.call();
          throw const FormatException(
              'تعذر تحميل المنيو المنشور. جارٍ إعادة المحاولة.');
        }
        final photo = await _present<MerchantOfferMenuPhoto>(
            'اختيار من المنيو',
            Builder(
              builder: (context) => widget.menu.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('لا توجد صور أصناف متاحة لهذا الفرع.'),
                    )
                  : Column(children: [
                      for (final photo in widget.menu)
                        ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox.square(
                                dimension: 44, child: _photo(url: photo.url)),
                          ),
                          title: Text(photo.label),
                          onTap: () => Navigator.pop(context, photo),
                        ),
                    ]),
            ));
        return photo == null
            ? null
            : MerchantOfferCoverChoice('menu',
                url: photo.url, label: photo.label);
      default:
        return const MerchantOfferCoverChoice('automatic');
    }
  }

  Future<MerchantOfferCoverChoice?> _remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('حذف صورة العرض؟'),
        content: const Text('ستُفصل الصورة عن هذا العرض عند الحفظ.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('حذف')),
        ],
      ),
    );
    return confirmed == true ? const MerchantOfferCoverChoice('none') : null;
  }

  Future<MerchantOfferCoverChoice?> _crop() async {
    final previous = widget.choice;
    final original = previous.originalPath ?? previous.path;
    final bytes = original == null
        ? await _download(_url!)
        : await File(original).readAsBytes();
    final preview = await compute(_makePreview, bytes);
    if (!mounted || !widget.enabled) return null;
    final selection = await showDialog<List<double>>(
      context: context,
      builder: (_) => _CropDialog(preview: preview, initial: previous.crop),
    );
    if (selection == null || !mounted || !widget.enabled) return null;
    final cropped =
        await compute(_renderCrop, (bytes: bytes, selection: selection));
    return MerchantOfferCoverChoice(
      'custom',
      label: previous.label ?? widget.automaticPhoto?.label,
      path: await _store(cropped, 'jpg'),
      originalPath: original ?? await _store(bytes, 'img'),
      crop: selection,
    );
  }

  @override
  Widget build(BuildContext context) {
    final choice = widget.choice;
    final hasPhoto = _url != null || choice.path != null;
    final allowed = widget.enabled && !_busy;
    final source = switch (choice.source) {
      'automatic' => widget.automaticPhoto?.label ?? 'لا توجد صورة متاحة',
      'file' => 'من الجهاز',
      'menu' => 'من المنيو · ${choice.label ?? ''}',
      'custom' => 'صورة مخصصة',
      'none' => 'بدون صورة',
      _ => 'الصورة الحالية',
    };
    final primary = choice.source == 'none'
        ? 'إضافة صورة'
        : hasPhoto
            ? 'تغيير'
            : 'اختيار صورة';
    return LayoutBuilder(builder: (context, constraints) {
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final size = viewportWidth < 355
          ? 64.0
          : viewportWidth < 500
              ? 76.0
              : 94.0;
      final theme = Theme.of(context).textTheme;
      final actions = Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _yellow,
              foregroundColor: _navy,
              minimumSize: const Size(48, 44),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: allowed ? () => _change(_choose) : null,
            child: Text(primary),
          ),
          if (hasPhoto) ...[
            TextButton(
                onPressed: allowed ? () => _change(_crop) : null,
                child: const Text('قصّ')),
            TextButton(
                onPressed: allowed ? () => _change(_remove) : null,
                child: const Text('حذف')),
          ],
        ],
      );
      final compact =
          constraints.maxWidth < MediaQuery.textScalerOf(context).scale(330);
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('صورة العرض',
                    style: theme.titleSmall
                        ?.copyWith(color: _navy, fontWeight: FontWeight.w800)),
                Text('اختياري',
                    style: theme.bodySmall
                        ?.copyWith(color: const Color(0xFF526881))),
              ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              button: true,
              label: primary,
              child: InkWell(
                onTap: allowed ? () => _change(_choose) : null,
                borderRadius: BorderRadius.circular(13),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: SizedBox.square(
                    dimension: size,
                    child: _photo(path: choice.path, url: _url),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(
                      choice.source == 'automatic'
                          ? 'تلقائي'
                          : hasPhoto
                              ? 'الغلاف الحالي'
                              : 'بدون صورة',
                      style: theme.titleSmall?.copyWith(
                          color: _navy, fontWeight: FontWeight.w700)),
                  if (choice.source != 'none')
                    Text(source, style: theme.bodySmall),
                  if (!compact) actions,
                ])),
          ]),
          if (compact) ...[const SizedBox(height: 8), actions],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ]),
      );
    });
  }
}

Widget _photo({String? path, String? url}) {
  const fallback = ColoredBox(
    color: _surface,
    child: Center(child: Icon(Icons.image_outlined, color: _navy)),
  );
  if (path != null) {
    return Image.file(File(path),
        fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback);
  }
  if (url != null) {
    return Image.network(url,
        fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback);
  }
  return fallback;
}

Future<String> _store(Uint8List bytes, String extension) async {
  final support = await getApplicationSupportDirectory();
  final directory = await Directory('${support.path}/offer-draft-images')
      .create(recursive: true);
  final output = File('${directory.path}/${const Uuid().v4()}.$extension');
  await output.writeAsBytes(bytes, flush: true);
  return output.path;
}

Future<Uint8List> _download(String url) async {
  final client = http.Client();
  try {
    final response = await client
        .send(http.Request('GET', Uri.parse(url)))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > _maxBytes) {
      throw const FormatException('تعذّر قراءة الصورة أو تجاوز حجمها ٣ م.ب.');
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk
        in response.stream.timeout(const Duration(seconds: 12))) {
      if (data.length + chunk.length > _maxBytes)
        throw const FormatException('الحد الأقصى للصورة ٣ م.ب.');
      data.add(chunk);
    }
    return data.takeBytes();
  } finally {
    client.close();
  }
}

image.Image _decode(Uint8List bytes) {
  final decoder = image.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width * info.height > 24000000) {
    throw const FormatException(
        'تعذّرت قراءة الصورة أو كانت أبعادها كبيرة جدًا.');
  }
  final decoded = decoder!.decodeFrame(0);
  if (decoded == null) throw const FormatException('تعذّرت قراءة الصورة.');
  return image.bakeOrientation(decoded);
}

({Uint8List bytes, String extension}) _validateFile(Uint8List bytes) {
  final decoded = _decode(bytes);
  if (image.GifDecoder().isValidFile(bytes))
    return (bytes: bytes, extension: 'gif');
  if (image.PngDecoder().isValidFile(bytes))
    return (bytes: bytes, extension: 'png');
  final corrected = image.encodeJpg(decoded, quality: 88);
  if (corrected.length > _maxBytes)
    throw const FormatException('الحد الأقصى للصورة ٣ م.ب.');
  return (bytes: corrected, extension: 'jpg');
}

({Uint8List bytes, int width, int height}) _makePreview(Uint8List bytes) {
  final original = _decode(bytes);
  final preview = math.max(original.width, original.height) <= 1024
      ? original
      : image.copyResize(original,
          width: original.width >= original.height ? 1024 : null,
          height: original.height > original.width ? 1024 : null);
  return (
    bytes: image.encodePng(preview),
    width: original.width,
    height: original.height
  );
}

Rect _cropRect(double width, double height, List<double> selection) {
  final side = math.min(width, height) / selection[2];
  final x = (width * selection[0] - side / 2).clamp(0.0, width - side);
  final y = (height * selection[1] - side / 2).clamp(0.0, height - side);
  return Rect.fromLTWH(x, y, side, side);
}

Uint8List _renderCrop(({Uint8List bytes, List<double> selection}) args) {
  final original = _decode(args.bytes);
  final rect = _cropRect(
      original.width.toDouble(), original.height.toDouble(), args.selection);
  final side = math.max(1, rect.width.floor());
  final crop = image.copyCrop(original,
      x: rect.left.floor(), y: rect.top.floor(), width: side, height: side);
  return image.encodeJpg(
      side > 1024 ? image.copyResize(crop, width: 1024) : crop,
      quality: 90);
}

class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.preview, this.initial});

  final ({Uint8List bytes, int width, int height}) preview;
  final List<double>? initial;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  static const _reset = [0.5, 0.5, 1.0];
  late List<double> _selection = widget.initial ?? _reset;

  @override
  Widget build(BuildContext context) {
    final width = widget.preview.width.toDouble();
    final height = widget.preview.height.toDouble();
    final rect = _cropRect(width, height, _selection);
    return AlertDialog(
      title: const Text('قصّ صورة العرض'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(builder: (_, constraints) {
                final scale = constraints.maxWidth / rect.width;
                return GestureDetector(
                  onPanUpdate: (event) {
                    final x = (rect.center.dx - event.delta.dx / scale) / width;
                    final y =
                        (rect.center.dy - event.delta.dy / scale) / height;
                    setState(() => _selection = [
                          x.clamp(rect.width / 2 / width,
                              1 - rect.width / 2 / width),
                          y.clamp(rect.height / 2 / height,
                              1 - rect.height / 2 / height),
                          _selection[2],
                        ]);
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(fit: StackFit.expand, children: [
                      Positioned(
                        left: -rect.left * scale,
                        top: -rect.top * scale,
                        width: width * scale,
                        height: height * scale,
                        child: Image.memory(widget.preview.bytes,
                            fit: BoxFit.fill),
                      ),
                    ]),
                  ),
                );
              }),
            ),
            Slider(
              value: _selection[2],
              min: 1,
              max: 4,
              semanticFormatterCallback: (zoom) =>
                  'التكبير ${zoom.toStringAsFixed(1)}',
              onChanged: (zoom) => setState(() => _selection = [
                    rect.center.dx / width,
                    rect.center.dy / height,
                    zoom
                  ]),
            ),
            TextButton(
              onPressed: () => setState(() => _selection = _reset),
              child: const Text('إعادة الضبط'),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء')),
        FilledButton(
            onPressed: () => Navigator.pop(context, _selection),
            child: const Text('استخدام الصورة')),
      ],
    );
  }
}

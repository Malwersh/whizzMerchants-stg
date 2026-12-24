import 'package:flutter/material.dart';
import 'application_legal_bundle.dart';
import 'application_legal_service.dart';
import 'application_legal_screen.dart';

class ApplicationLegalConsent extends StatefulWidget {
  final ValueChanged<ApplicationLegalBundle?> onChanged;
  final ApplicationLegalService? service;
  final bool enabled;
  final bool collapsibleDocuments;
  final String? sectionTitle;
  final double textSize;
  const ApplicationLegalConsent({
    super.key,
    required this.onChanged,
    this.service,
    this.enabled = true,
    this.collapsibleDocuments = false,
    this.sectionTitle,
    this.textSize = 14,
  });
  @override
  State<ApplicationLegalConsent> createState() =>
      _ApplicationLegalConsentState();
}

class _ApplicationLegalConsentState extends State<ApplicationLegalConsent> {
  ApplicationLegalBundle? bundle;
  bool checked = false, busy = false;
  bool showDocuments = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      checked = false;
      bundle = null;
      error = null;
    });
    try {
      final b = await (widget.service ?? ApplicationLegalService.instance)
          .load(refresh: true);
      if (mounted) setState(() => bundle = b);
    } catch (_) {
      if (mounted)
        setState(() => error = 'تعذر تحميل السياسات المنشورة. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _openDocument(Map<String, dynamic> document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ApplicationLegalScreen(documentId: document['id'], bundle: bundle),
      ),
    );
  }

  Widget _documents(ApplicationLegalBundle legal) {
    if (widget.collapsibleDocuments) {
      return ExpansionTile(
        title: const Text('قراءة السياسات والشروط'),
        leading: const Icon(Icons.description_outlined, size: 20),
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        children: _documentRows(legal),
      );
    }
    return Wrap(children: [
      for (final document in legal.documents)
        TextButton(
          onPressed: () => _openDocument(document),
          child: Text(document['title'],
              style: const TextStyle(fontSize: 13, color: Color(0xFF00296B))),
        ),
    ]);
  }

  List<Widget> _documentRows(ApplicationLegalBundle legal) => [
        for (final document in legal.documents)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(document['title']),
            trailing: Icon(
              widget.sectionTitle != null &&
                      Directionality.of(context) == TextDirection.rtl
                  ? Icons.chevron_left
                  : Icons.chevron_right,
              size: 20,
            ),
            onTap: () => _openDocument(document),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final title = widget.sectionTitle;
    final legal = bundle;
    final english = Directionality.of(context) == TextDirection.ltr;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (title != null)
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: widget.textSize + 2,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF00296B),
                    )),
            if (legal != null)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: EdgeInsets.zero,
                  foregroundColor: const Color(0xFF06579C),
                ),
                onPressed: () => setState(() => showDocuments = !showDocuments),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(english ? 'Read policies' : 'قراءة السياسات',
                          style: TextStyle(fontSize: widget.textSize)),
                    ),
                  Icon(showDocuments ? Icons.expand_less : Icons.expand_more,
                      size: 16),
                ]),
              ),
          ],
        ),
      if (title != null && legal != null && showDocuments)
        ..._documentRows(legal),
      if (busy && title == null)
        const LinearProgressIndicator(color: Color(0xFF00296B)),
      if (busy && title != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(english ? 'Loading policies…' : 'جارٍ تحميل السياسات…',
              style: const TextStyle(color: Color(0xFF50677E))),
        ),
      if (error != null && title == null)
        Text(error!, style: const TextStyle(color: Color(0xFF00296B))),
      if (error != null && title == null)
        TextButton(
            onPressed: () {
              widget.onChanged(null);
              load();
            },
            child: const Text('إعادة تحميل السياسات',
                style: TextStyle(color: Color(0xFF00296B)))),
      if (error != null && title != null)
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFFFF6EF),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                    english ? 'Policies unavailable.' : 'تعذّر تحميل السياسات.',
                    style: const TextStyle(color: Color(0xFF93371C))),
                TextButton(
                  onPressed: () {
                    widget.onChanged(null);
                    load();
                  },
                  child: Text(english ? 'Retry' : 'إعادة المحاولة'),
                ),
              ],
            ),
          ),
        ),
      CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: title != null
              ? ListTileControlAffinity.leading
              : ListTileControlAffinity.platform,
          titleAlignment: title != null ? ListTileTitleAlignment.top : null,
          value: checked,
          activeColor:
              title != null ? const Color(0xFF06579C) : const Color(0xFF00296B),
          onChanged: widget.enabled && bundle != null
              ? (v) {
                  setState(() => checked = v ?? false);
                  widget.onChanged(checked ? bundle : null);
                }
              : null,
          title: Text(
              title != null && english
                  ? 'I agree to the terms of use and acknowledge reading the privacy and cancellation and return policies.'
                  : 'أوافق على سياسة الاستخدام والشروط والأحكام، وأقر باطلاعي على سياسة الخصوصية وسياسة الإلغاء والإرجاع.',
              style: TextStyle(
                  fontSize: widget.textSize,
                  height: title != null ? 1.75 : 1.6,
                  color: const Color(0xFF00296B)))),
      if (title == null && legal != null) _documents(legal),
    ]);
  }
}

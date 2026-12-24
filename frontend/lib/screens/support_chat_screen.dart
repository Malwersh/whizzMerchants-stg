import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../core/design_system/merchant_management_theme.dart';
import '../core/design_system/merchant_support_theme.dart';
import '../providers/business_provider.dart';
import '../providers/session_provider.dart';
import '../services/support_chat_service.dart';
import '../widgets/support_attachment_image.dart';
import '../widgets/support_category_selector.dart';
import '../widgets/floating_support_chat.dart';

/// One authenticated branch conversation with central support only.
class SupportChatScreen extends ConsumerStatefulWidget {
  const SupportChatScreen({super.key});
  @override
  ConsumerState<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends ConsumerState<SupportChatScreen>
    with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _selector = GlobalKey<SupportCategorySelectorState>();
  bool _choosingIssue = false;
  final _chat = SupportChatService();
  bool _starting = false,
      _started = false,
      _uploading = false,
      _sending = false;
  String? _branchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _branchId = ref.read(sessionProvider).businessId;
    _started = _branchId != null && _chat.hasActiveSession(_branchId!);
    _chat.addListener(_changed);
    _text.text = _chat.draft;
    _text.addListener(_draftChanged);
  }

  void _draftChanged() => _chat.setDraft(_text.text);

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _connect(
      [String category = 'human_agent', String description = 'مساعدة']) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final business = await ref.read(businessProvider.future);
      if (!mounted || business == null || business.id != _branchId) return;
      await _chat.startCategorizedChat(
        merchantId: business.id,
        merchantName: business.name,
        merchantEmail: business.email,
        category: category,
        categoryDescription: description,
      );
      if (mounted) {
        if (_text.text.isEmpty && _chat.draft.isNotEmpty) {
          _text.text = _chat.draft;
        }
        setState(() => _started = true);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('تعذر فتح محادثة الدعم؛ تحقق من اختيار الفرع والاتصال.')));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _started &&
        !_chat.isConnected &&
        _chat.connectionStatus != 'session_ended') {
      _connect();
    }
  }

  Future<void> _send() async {
    final value = _text.text.trim();
    if (value.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final queued = await _chat.sendMessage(value);
      if (!mounted) return;
      // A queued message stays pending until its server receipt arrives.
      if (queued && _text.text.trim() == value) _text.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _image([ImageSource source = ImageSource.gallery]) async {
    if (_uploading || !_chat.isConnected) return;
    setState(() => _uploading = true);
    try {
      final image = await ImagePicker().pickImage(
          source: source, maxWidth: 1920, maxHeight: 1920, imageQuality: 85);
      if (image == null || !mounted) return;
      var captionText = '';
      final caption = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('إضافة وصف للصورة'),
          content: TextField(
              maxLength: 4000, onChanged: (value) => captionText = value),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء')),
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, captionText),
                child: const Text('إرسال')),
          ],
        ),
      );
      if (!mounted || caption == null) return;
      await _chat.sendImageMessage(
          File(image.path), caption.isEmpty ? null : caption);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر اختيار الصورة أو إرسالها؛ حاول مجددًا.')));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _chooseImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('اختيار من الصور'),
            onTap: () => Navigator.pop(context, ImageSource.gallery)),
        ListTile(
            leading: const Icon(Icons.camera_alt),
            title: const Text('التقاط صورة'),
            onTap: () => Navigator.pop(context, ImageSource.camera)),
      ])),
    );
    if (mounted && source != null) await _image(source);
  }

  void _minimize() {
    ref.read(floatingChatProvider.notifier).showFloatingChat();
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chat.removeListener(_changed);
    _chat.flushDraft();
    _text.removeListener(_draftChanged);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _back() {
    if (_choosingIssue && !_started) {
      _selector.currentState?.showTopics();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmEnd() async {
    final close = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_label('إنهاء المحادثة؟', 'End conversation?')),
        content: Text(_label(
          'سيبقى سجل المحادثة محفوظًا لدى الدعم.',
          'Support will retain the conversation history.',
        )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_label('رجوع', 'Back'))),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_label('إنهاء', 'End'))),
        ],
      ),
    );
    if (close == true) await _chat.endSession();
  }

  String _label(String ar, String en) =>
      Directionality.of(context) == TextDirection.rtl ? ar : en;

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      if (!next.isAuthenticated || next.businessId != _branchId) {
        _text.clear();
        if (mounted) Navigator.of(context).pop();
      }
    });
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final theme = MerchantManagementTheme.of(context);
    return Theme(
      data: theme.apply(Theme.of(context), rtl: rtl),
      child: PopScope(
        canPop: !_choosingIssue || _started,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _choosingIssue && !_started) _back();
        },
        child: Scaffold(
          backgroundColor: MerchantManagementTheme.background,
          body: LayoutBuilder(builder: (context, constraints) {
            final sizes = MerchantSupportTheme(constraints.maxWidth);
            return Column(children: [
              _header(sizes),
              Expanded(
                child: SafeArea(
                  top: false,
                  bottom: !_started,
                  child: _started
                      ? _conversation(sizes)
                      : SupportCategorySelector(
                          key: _selector,
                          busy: _starting,
                          onCategorySelected: _connect,
                          onIssueScreenChanged: (value) =>
                              setState(() => _choosingIssue = value),
                        ),
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _header(MerchantSupportTheme sizes) {
    final iconStyle = IconButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: Size.square(sizes.target),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: MerchantManagementTheme.navy,
        child: SafeArea(
          bottom: false,
          child: Center(
            child: Container(
              constraints: BoxConstraints(
                maxWidth: 1024,
                minHeight: sizes.header,
              ),
              padding:
                  EdgeInsets.symmetric(horizontal: sizes.gutter, vertical: 5),
              child: Row(children: [
                IconButton(
                  tooltip: _label('رجوع', 'Back'),
                  style: iconStyle,
                  onPressed: _back,
                  icon:
                      Icon(Icons.arrow_back_ios_new_rounded, size: sizes.icon),
                ),
                Expanded(
                  child: Center(
                    child: Image.asset(
                      MerchantManagementTheme.whiteWordmarkAsset,
                      width: sizes.logoWidth,
                      height: sizes.logoHeight,
                      semanticLabel: 'Wizz',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _label('تصغير المحادثة', 'Minimize conversation'),
                  style: iconStyle,
                  onPressed: _minimize,
                  icon: Icon(Icons.remove, size: sizes.icon),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _conversation(MerchantSupportTheme sizes) {
    final closed = _chat.connectionStatus == 'session_ended';
    final hasNotice =
        _chat.error != null || (!_chat.isConnected && !_chat.isConnecting);
    return Column(children: [
      if (_chat.isConnecting || _chat.historyLoading)
        const LinearProgressIndicator(minHeight: 2),
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: sizes.wide ? 800 : MerchantSupportTheme.maxContentWidth,
            ),
            child: LayoutBuilder(builder: (context, constraints) {
              final bubbleWidth =
                  (constraints.maxWidth - sizes.gutter * 2) * .85;
              return CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      sizes.gutter,
                      sizes.top,
                      sizes.gutter,
                      16,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _chatMeta(sizes),
                          if (hasNotice)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: SupportPanel(
                                radius: 8,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _chat.error ??
                                            (closed
                                                ? _label('أُغلقت المحادثة',
                                                    'Conversation ended')
                                                : _label('انقطع الاتصال بالدعم',
                                                    'Support disconnected')),
                                        style: sizes.text(sizes.secondary,
                                            muted: true),
                                      ),
                                      TextButton(
                                        onPressed:
                                            _starting ? null : () => _connect(),
                                        child: Text(closed
                                            ? _label('محادثة جديدة',
                                                'New conversation')
                                            : _label(
                                                'إعادة الاتصال', 'Reconnect')),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (_chat.historyError != null)
                            TextButton(
                              onPressed: () => _chat.loadHistory(),
                              child: Text(_label(
                                '${_chat.historyError}؛ إعادة المحاولة',
                                '${_chat.historyError} · Retry',
                              )),
                            ),
                          if (_chat.nextCursor != null)
                            TextButton(
                              onPressed: _chat.historyLoading
                                  ? null
                                  : () => _chat.loadHistory(older: true),
                              child: Text(_label(
                                  'عرض الرسائل الأقدم', 'Show older messages')),
                            ),
                          if (_chat.messages.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 36),
                              child: Column(children: [
                                const Icon(Icons.chat_bubble_outline,
                                    size: 32,
                                    color: MerchantManagementTheme.muted),
                                const SizedBox(height: 10),
                                Text(
                                  _label('اكتب تفاصيل المشكلة لبدء المحادثة.',
                                      'Describe the issue to start the conversation.'),
                                  textAlign: TextAlign.center,
                                  style: sizes.text(sizes.body, muted: true),
                                ),
                              ]),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding:
                        EdgeInsets.fromLTRB(sizes.gutter, 0, sizes.gutter, 14),
                    sliver: SliverList.builder(
                      itemCount: _chat.messages.length,
                      itemBuilder: (context, index) =>
                          _message(index, sizes, bubbleWidth),
                    ),
                  ),
                ],
              );
            }),
          ),
        ),
      ),
      if (!closed) _composer(sizes),
    ]);
  }

  Widget _chatMeta(MerchantSupportTheme sizes) {
    final issue = _chat.categoryDescription?.trim();
    return SupportPanel(
      radius: 10,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(Icons.support_outlined,
              size: sizes.icon, color: const Color(0xFF215781)),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_label('فريق دعم وزز', 'Wizz support team'),
                  style: sizes.text(sizes.rowTitle, bold: true)),
              if (issue != null && issue.isNotEmpty)
                Text(issue, style: sizes.text(sizes.secondary, muted: true)),
            ],
          )),
          if (_chat.isConnected)
            IconButton(
              tooltip: _label('إنهاء المحادثة', 'End conversation'),
              onPressed: _confirmEnd,
              icon:
                  const Icon(Icons.close, color: MerchantManagementTheme.navy),
            ),
        ]),
      ),
    );
  }

  Widget _message(int index, MerchantSupportTheme sizes, double maxWidth) {
    final message = _chat.messages[index];
    final own = message.senderType == 'merchant';
    final unknown = message.deliveryStatus == 'unknown';
    return Align(
      alignment: own
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: own ? const Color(0xFFFFF1BD) : Colors.white,
          borderRadius: BorderRadiusDirectional.only(
            topStart: Radius.circular(own ? 4 : 13),
            topEnd: Radius.circular(own ? 13 : 4),
            bottomStart: const Radius.circular(13),
            bottomEnd: const Radius.circular(13),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.text.isNotEmpty)
              Text(message.text, style: sizes.text(sizes.body)),
            if (message.isUploading) const LinearProgressIndicator(),
            if (message.attachmentId != null &&
                message.deliveryStatus != 'pending' &&
                !unknown)
              SupportAttachmentImage(
                foregroundColor: MerchantManagementTheme.ink,
                key: ValueKey('${_chat.sessionId}/${message.attachmentId}'),
                load: () => _chat.loadAttachment(message.attachmentId!),
              ),
            if (own && message.deliveryStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  switch (message.deliveryStatus) {
                    'accepted' => _label('تم الإرسال', 'Sent'),
                    'pending' =>
                      _label('جارٍ تأكيد الإرسال…', 'Confirming delivery…'),
                    'failed' => _label('تعذر إرسال الصورة؛ اخترها مجددًا',
                        'Image failed to send. Select it again.'),
                    _ => _label('لم يتأكد الإرسال', 'Delivery unconfirmed'),
                  },
                  style: sizes.text(11, muted: true),
                ),
              ),
            if (unknown)
              TextButton(
                onPressed: !_chat.isConnected
                    ? null
                    : () => _chat.retryMessage(message.clientMessageId!),
                child: Text(_label('إعادة المحاولة', 'Retry')),
              ),
          ],
        ),
      ),
    );
  }

  Widget _composer(MerchantSupportTheme sizes) {
    final closed = _chat.connectionStatus == 'session_ended';
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: MerchantSupportTheme.border)),
      ),
      child: SafeArea(
        top: false,
        minimum: EdgeInsets.fromLTRB(sizes.gutter, 12, sizes.gutter, 12),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: sizes.wide ? 744 : 992),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                onPressed:
                    _chat.isConnected && !_uploading ? _chooseImage : null,
                tooltip: _label('إرفاق صورة', 'Attach image'),
                icon: const Icon(Icons.image_outlined),
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  maxLength: 4000,
                  minLines: 1,
                  maxLines: MediaQuery.sizeOf(context).height < 500 ? 2 : 4,
                  style: sizes.text(sizes.body),
                  decoration: InputDecoration(
                    hintText: _label('اكتب رسالتك…', 'Write a message…'),
                    counterText: '',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD6E1)),
                    ),
                  ),
                  onSubmitted: (_) {
                    if (_chat.isConnected && !closed) _send();
                  },
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder(
                valueListenable: _text,
                builder: (context, value, _) => IconButton(
                  tooltip: _label('إرسال', 'Send'),
                  onPressed: _chat.isConnected &&
                          !_sending &&
                          value.text.trim().isNotEmpty
                      ? _send
                      : null,
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(50),
                    backgroundColor: MerchantManagementTheme.yellow,
                    foregroundColor: MerchantManagementTheme.navy,
                    disabledBackgroundColor: const Color(0xFFE7EBEF),
                    disabledForegroundColor: const Color(0xFF8796A4),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.send_outlined),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../core/design_system/merchant_management_theme.dart';
import '../core/design_system/merchant_support_theme.dart';
import '../l10n/app_localizations.dart';

class SupportCategorySelector extends StatefulWidget {
  const SupportCategorySelector({
    super.key,
    required this.onCategorySelected,
    this.busy = false,
    this.onIssueScreenChanged,
  });

  final void Function(String category, String description) onCategorySelected;
  final bool busy;
  final ValueChanged<bool>? onIssueScreenChanged;

  @override
  State<SupportCategorySelector> createState() =>
      SupportCategorySelectorState();
}

class SupportCategorySelectorState extends State<SupportCategorySelector> {
  String? _topicId;

  void showTopics() => _setTopic(null);

  void _setTopic(String? id) {
    setState(() => _topicId = id);
    widget.onIssueScreenChanged?.call(id != null);
  }

  List<_SupportTopic> _getCategories(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return [
      _SupportTopic(
        id: 'order_management',
        title: l10n.categoryOrderManagement,
        description: l10n.categoryOrderManagementDesc,
        icon: Icons.shopping_bag_outlined,
        examples: [
          l10n.categoryOrderManagementExample1,
          l10n.categoryOrderManagementExample2,
          l10n.categoryOrderManagementExample3,
        ],
      ),
      _SupportTopic(
        id: 'payment_issues',
        title: l10n.categoryPaymentIssues,
        description: l10n.categoryPaymentIssuesDesc,
        icon: Icons.payment_outlined,
        examples: [
          l10n.categoryPaymentIssuesExample1,
          l10n.categoryPaymentIssuesExample2,
          l10n.categoryPaymentIssuesExample3,
        ],
      ),
      _SupportTopic(
        id: 'account_issues',
        title: l10n.categoryAccountIssues,
        description: l10n.categoryAccountIssuesDesc,
        icon: Icons.person_outline,
        examples: [
          l10n.categoryAccountIssuesExample1,
          l10n.categoryAccountIssuesExample2,
          l10n.categoryAccountIssuesExample3,
        ],
      ),
      _SupportTopic(
        id: 'business_setup',
        title: l10n.categoryBusinessSetup,
        description: l10n.categoryBusinessSetupDesc,
        icon: Icons.store_outlined,
        examples: [
          l10n.categoryBusinessSetupExample1,
          l10n.categoryBusinessSetupExample2,
          l10n.categoryBusinessSetupExample3,
        ],
      ),
      _SupportTopic(
        id: 'technical_support',
        title: l10n.categoryTechnicalSupport,
        description: l10n.categoryTechnicalSupportDesc,
        icon: Icons.bug_report_outlined,
        examples: [
          l10n.categoryTechnicalSupportExample1,
          l10n.categoryTechnicalSupportExample2,
          l10n.categoryTechnicalSupportExample3,
        ],
      ),
      _SupportTopic(
        id: 'human_agent',
        title: l10n.categoryHumanAgent,
        description: l10n.categoryHumanAgentDesc,
        icon: Icons.support_agent_outlined,
        examples: [
          l10n.categoryHumanAgentExample1,
          l10n.categoryHumanAgentExample2,
          l10n.categoryHumanAgentExample3,
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final categories = _getCategories(context);
    final direct = categories.last;
    final topics = categories.take(categories.length - 1).toList();
    final selected = _topicId == null
        ? null
        : topics.firstWhere((topic) => topic.id == _topicId);
    return LayoutBuilder(builder: (context, constraints) {
      final sizes = MerchantSupportTheme(constraints.maxWidth);
      return SingleChildScrollView(
        key: ValueKey(_topicId),
        padding: EdgeInsets.fromLTRB(sizes.gutter, sizes.top, sizes.gutter, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MerchantSupportTheme.maxContentWidth - sizes.gutter * 2,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.busy) const LinearProgressIndicator(minHeight: 2),
                if (selected != null)
                  _buildIssues(selected, sizes, rtl)
                else ...[
                  Text(rtl ? 'كيف نساعدك؟' : 'How can we help?',
                      style: sizes.text(sizes.title, bold: true)),
                  const SizedBox(height: 5),
                  Text(
                    rtl
                        ? 'اختر موضوعًا أو اطلب المساعدة مباشرة.'
                        : 'Choose a topic or contact support directly.',
                    style: sizes.text(sizes.body, muted: true),
                  ),
                  SizedBox(height: sizes.wide ? 25 : (sizes.compact ? 18 : 22)),
                  _homeLayout(sizes, topics, direct, rtl),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _homeLayout(MerchantSupportTheme sizes, List<_SupportTopic> topics,
      _SupportTopic direct, bool rtl) {
    Widget section(String title, Widget child) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: sizes.text(sizes.sectionTitle, bold: true)),
            const SizedBox(height: 11),
            child,
          ],
        );

    final grid = section(
      rtl ? 'مواضيع الدعم' : 'Support topics',
      Column(
        children: [
          for (var i = 0; i < topics.length; i += 2) ...[
            if (i != 0) SizedBox(height: sizes.gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _tile(topics[i], sizes)),
                  SizedBox(width: sizes.gap),
                  Expanded(
                      child: i + 1 < topics.length
                          ? _tile(topics[i + 1], sizes)
                          : const SizedBox()),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    final quick = section(
      rtl ? 'مساعدة سريعة' : 'Quick help',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _choicePanel(
            sizes,
            topics
                .take(4)
                .map((topic) => (
                      topic.examples.first,
                      () => widget.onCategorySelected(
                          topic.id, topic.examples.first),
                    ))
                .toList(),
            quick: true,
          ),
          const SizedBox(height: 17),
          SupportPanel(
            child: Padding(
              padding: EdgeInsets.all(sizes.medium ? 18 : 15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(Icons.support_outlined,
                        size: sizes.icon, color: MerchantManagementTheme.navy),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(
                      rtl ? 'تواصل مع فريق دعم وزز' : 'Contact Wizz support',
                      style: sizes.text(sizes.rowTitle, bold: true),
                    )),
                  ]),
                  const SizedBox(height: 11),
                  FilledButton.icon(
                    onPressed: widget.busy
                        ? null
                        : () => widget.onCategorySelected(
                            direct.id, direct.description),
                    style: FilledButton.styleFrom(
                      backgroundColor: MerchantManagementTheme.yellow,
                      foregroundColor: MerchantManagementTheme.navy,
                      minimumSize: Size(0, sizes.wide ? 52 : 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.chat_bubble_outline, size: 20),
                    label: Text(rtl ? 'بدء محادثة' : 'Start a conversation',
                        style: sizes.text(sizes.body, bold: true)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    return sizes.wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: grid),
            const SizedBox(width: 28),
            Expanded(flex: 2, child: quick),
          ])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            grid,
            SizedBox(height: sizes.medium ? 28 : 24),
            quick,
          ]);
  }

  Widget _tile(_SupportTopic topic, MerchantSupportTheme sizes) {
    return SupportPanel(
      child: InkWell(
        onTap: widget.busy ? null : () => _setTopic(topic.id),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: sizes.tileHeight),
          child: Padding(
            padding: EdgeInsets.all(sizes.tileInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Icon(topic.icon,
                        size: sizes.tileIcon,
                        color: MerchantManagementTheme.navy),
                    _arrow(sizes.medium ? 18 : 15),
                  ],
                ),
                const SizedBox(height: 9),
                Text(topic.title,
                    style: sizes.text(sizes.rowTitle, bold: true)),
                const SizedBox(height: 2),
                Text(topic.description,
                    style: sizes.text(sizes.secondary, muted: true)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIssues(
      _SupportTopic topic, MerchantSupportTheme sizes, bool rtl) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Container(
            width: sizes.topicIconBox,
            height: sizes.topicIconBox,
            decoration: BoxDecoration(
              color: MerchantSupportTheme.goldTint,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(topic.icon,
                size: sizes.icon, color: MerchantManagementTheme.navy),
          ),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(topic.title, style: sizes.text(sizes.title, bold: true)),
              Text(
                rtl
                    ? 'حدد المشكلة التي تحتاج إلى المساعدة بشأنها.'
                    : 'Select the issue you need help with.',
                style: sizes.text(sizes.secondary, muted: true),
              ),
            ],
          )),
        ]),
        const SizedBox(height: 22),
        ConstrainedBox(
          constraints:
              BoxConstraints(maxWidth: sizes.wide ? 680 : double.infinity),
          child: _choicePanel(sizes, [
            for (final issue in topic.examples)
              (issue, () => widget.onCategorySelected(topic.id, issue)),
            (
              rtl ? 'موضوع آخر' : 'Other issue',
              () => widget.onCategorySelected(topic.id, topic.description)
            ),
          ]),
        ),
      ],
    );
  }

  Widget _choicePanel(
      MerchantSupportTheme sizes, List<(String, VoidCallback)> choices,
      {bool quick = false}) {
    return SupportPanel(
      radius: quick ? 11 : 12,
      child: Column(children: [
        for (final (index, choice) in choices.indexed) ...[
          if (index != 0)
            const Divider(height: 1, color: MerchantSupportTheme.border),
          InkWell(
            onTap: widget.busy ? null : choice.$2,
            child: Container(
              constraints:
                  BoxConstraints(minHeight: quick ? sizes.quickHeight : 60),
              padding: EdgeInsets.symmetric(
                horizontal: quick ? 14 : sizes.tileInset,
                vertical: quick ? 12 : 14,
              ),
              child: Row(children: [
                Expanded(
                    child: Text(choice.$1,
                        style: sizes.text(sizes.body).copyWith(
                              fontWeight:
                                  quick ? FontWeight.w400 : FontWeight.w600,
                            ))),
                const SizedBox(width: 10),
                _arrow(17),
              ]),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _arrow(double size) => Icon(
        Icons.arrow_forward_ios,
        size: size,
        color: const Color(0xFF74869A),
      );
}

class _SupportTopic {
  const _SupportTopic({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.examples,
  });

  final String id, title, description;
  final IconData icon;
  final List<String> examples;
}

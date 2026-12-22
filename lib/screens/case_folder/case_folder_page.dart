import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../models/crm_models.dart';
import '../../services/crm_repository.dart';
import '../../shared/user_profile.dart';
import '../case_progress_stepper_page.dart';
import 'case_folder_editors.dart';

// ============================================================================
// YAN360 Legal CRM — Unified Role-Adaptive Case Folder ("Ish Jildi")
// Place at: lib/screens/case_folder/case_folder_page.dart
// ============================================================================

class CaseFolderPage extends StatefulWidget {
  const CaseFolderPage({
    super.key,
    required this.contractId,
    this.initialTitle = 'Ish jildi',
  });

  final String contractId;
  final String initialTitle;

  /// One-line launcher from `_LinkedContractCard`, `_AdvokatContractsRoleView`,
  /// or `_ClientsDirectoryRoleView`.
  static Future<void> openFromLink(
    BuildContext context, {
    required String linkId,
    required String advocateId,
    required String clientId,
    required String clientName,
  }) async {
    final res = await CrmRepository.instance.ensureContractForLink(
      linkId: linkId,
      advocateId: advocateId,
      clientId: clientId,
      clientName: clientName,
    );
    if (!context.mounted) return;
    final contract = res.contract;
    if (contract == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.error ?? "Advokat hali ish jildini ochmagan."),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CaseFolderPage(
          contractId: contract.id,
          initialTitle:
              contract.clientName.isNotEmpty ? contract.clientName : clientName,
        ),
      ),
    );
  }

  @override
  State<CaseFolderPage> createState() => _CaseFolderPageState();
}

class _CaseFolderPageState extends State<CaseFolderPage> {
  String? _selectedCaseId;
  String _docCaseFilter = '';
  CrmDocCategory _docFilter = CrmDocCategory.prepared;
  bool _showExpenseTab = false;

  CrmPermissions get _perms => CrmRepository.instance.currentPermissions;

  @override
  void initState() {
    super.initState();
    CrmRepository.instance.loadContractBundle(widget.contractId);
    CrmRepository.instance.subscribeContract(widget.contractId);
  }

  @override
  void dispose() {
    CrmRepository.instance.unsubscribeContract(widget.contractId);
    super.dispose();
  }

  void _showSnack(String? msg) {
    if (msg == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openPartiesSheet(CrmBundle bundle) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.78,
        decoration: const BoxDecoration(
          color: YanColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _perms.canManageAllParties
                        ? 'Rekvizitlar (Barcha ishtirokchilar)'
                        : 'Mening rekvizitlarim',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                ),
                if (_perms.canManageAllParties ||
                    (_perms.canEditOwnParty && bundle.parties.isEmpty))
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      showPartyEditorSheet(
                        context,
                        contractId: bundle.contract.id,
                        isClientSelfEdit: !_perms.canManageAllParties,
                      );
                    },
                    icon: const Icon(CupertinoIcons.add, size: 18),
                    label: const Text("Qo'shish"),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: bundle.parties.isEmpty
                  ? const Center(
                      child: Text(
                        "Rekvizitlar hali kiritilmagan.",
                        style: TextStyle(color: YanColors.mutedText),
                      ),
                    )
                  : ListView.separated(
                      itemCount: bundle.parties.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final p = bundle.parties[i];
                        return _CardBox(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      p.subjectName.isNotEmpty
                                          ? p.subjectName
                                          : 'Ishtirokchi',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: YanColors.primaryNavy,
                                      ),
                                    ),
                                  ),
                                  _StatusPill(
                                    label: p.partyStatus,
                                    color: YanColors.primaryBlue,
                                  ),
                                  if (_perms.canManageAllParties ||
                                      _perms.canEditOwnParty)
                                    IconButton(
                                      icon: const Icon(
                                        CupertinoIcons.pencil,
                                        size: 18,
                                        color: YanColors.primaryBlue,
                                      ),
                                      onPressed: () {
                                        Navigator.of(context).pop();
                                        showPartyEditorSheet(
                                          context,
                                          contractId: bundle.contract.id,
                                          isClientSelfEdit:
                                              !_perms.canManageAllParties,
                                          existing: p,
                                        );
                                      },
                                    ),
                                  if (_perms.isAdvocateOrAdmin)
                                    IconButton(
                                      icon: const Icon(
                                        CupertinoIcons.trash,
                                        size: 18,
                                        color: YanColors.destructiveRed,
                                      ),
                                      onPressed: () async {
                                        Navigator.of(context).pop();
                                        _showSnack(
                                          await CrmRepository.instance
                                              .deleteParty(
                                            bundle.contract.id,
                                            p.id,
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                              if (p.passportOrStir.isNotEmpty)
                                _KvRow('Pasport / STIR', p.passportOrStir),
                              if (p.pinfl.isNotEmpty)
                                _KvRow('JSHSHIR', p.pinfl),
                              if (p.phone.isNotEmpty)
                                _KvRow('Telefon', p.phone),
                              if (p.address.isNotEmpty)
                                _KvRow('Manzil', p.address),
                              if (p.bankDetails.isNotEmpty)
                                _KvRow('Bank', p.bankDetails),
                            ],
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

  @override
  Widget build(BuildContext context) {
    final tabCount = _perms.canViewFinance ? 5 : 4;

    return ValueListenableBuilder<CrmBundle?>(
      valueListenable: CrmRepository.instance.bundleNotifier(widget.contractId),
      builder: (context, bundle, _) {
        final title = bundle?.contract.clientName.isNotEmpty == true
            ? bundle!.contract.clientName
            : widget.initialTitle;
        final code = bundle?.contract.caseCode ?? '';

        return DefaultTabController(
          length: tabCount,
          child: Scaffold(
            backgroundColor: YanColors.background,
            appBar: AppBar(
              backgroundColor: YanColors.white,
              foregroundColor: YanColors.primaryNavy,
              elevation: 0.5,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                  if (code.isNotEmpty)
                    Text(
                      code,
                      style: const TextStyle(
                        fontSize: 12,
                        color: YanColors.mutedText,
                      ),
                    ),
                ],
              ),
              actions: <Widget>[
                if (bundle != null)
                  IconButton(
                    tooltip: 'Rekvizitlar',
                    icon: const Icon(CupertinoIcons.person_crop_rectangle),
                    onPressed: () => _openPartiesSheet(bundle),
                  ),
                IconButton(
                  tooltip: 'Yangilash',
                  icon: const Icon(CupertinoIcons.refresh),
                  onPressed: () => CrmRepository.instance
                      .loadContractBundle(widget.contractId),
                ),
              ],
              bottom: TabBar(
                isScrollable: true,
                labelColor: YanColors.primaryBlue,
                unselectedLabelColor: YanColors.mutedText,
                indicatorColor: YanColors.primaryBlue,
                tabs: <Widget>[
                  const Tab(text: 'Umumiy'),
                  const Tab(text: 'Ishlarim'),
                  const Tab(text: 'Sud kunlari'),
                  const Tab(text: 'Hujjatlar'),
                  if (_perms.canViewFinance) const Tab(text: 'Moliya'),
                ],
              ),
            ),
            body: bundle == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    children: <Widget>[
                      _buildOverviewTab(bundle),
                      _buildCasesTab(bundle),
                      _buildHearingsTab(bundle),
                      _buildDocumentsTab(bundle),
                      if (_perms.canViewFinance) _buildFinanceTab(bundle),
                    ],
                  ),
          ),
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // TAB 1: UMUMIY (MODULE 1)
  // --------------------------------------------------------------------------
  Widget _buildOverviewTab(CrmBundle bundle) {
    final c = bundle.contract;
    return RefreshIndicator(
      onRefresh: () => CrmRepository.instance.loadContractBundle(c.id),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        c.contractNumber.isNotEmpty
                            ? 'Shartnoma № ${c.contractNumber}'
                            : 'Shartnoma pasporti',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                    ),
                    _StatusPill(label: c.status, color: YanColors.primaryBlue),
                  ],
                ),
                const SizedBox(height: 12),
                _KvRow('Ish kodi', c.caseCode.isEmpty ? '—' : c.caseCode),
                _KvRow('Ishonch bildiruvchi', c.clientName),
                _KvRow('Tuzilgan sana', formatCrmDate(c.contractDate)),
                _KvRow('Boshlangan vaqti', formatCrmDate(c.startDate)),
                _KvRow('Yakunlash muddati', formatCrmDate(c.deadlineDate)),
                if (c.linkedCaseNumbers.isNotEmpty)
                  _KvRow('Sud ishi №', c.linkedCaseNumbers),
                if (c.orderNumber.isNotEmpty)
                  _KvRow(
                    'Order',
                    '№ ${c.orderNumber} (${formatCrmDate(c.orderDate)})',
                  ),
                if (c.disputeSummary.isNotEmpty) ...<Widget>[
                  const Divider(height: 20, color: YanColors.divider),
                  const Text(
                    'Nizo haqida',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: YanColors.subtleText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    c.disputeSummary,
                    style: const TextStyle(color: YanColors.primaryNavy),
                  ),
                ],
                if (c.orderFilePath.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async => _showSnack(
                      await CrmRepository.instance.openFile(
                        storagePath: c.orderFilePath,
                        fileName: c.orderFileName,
                      ),
                    ),
                    icon: const Icon(CupertinoIcons.doc_checkmark),
                    label: Text(
                      c.orderFileName.isNotEmpty
                          ? 'Orderni ochish (${c.orderFileName})'
                          : 'Order PDF ni ochish',
                    ),
                  ),
                ],
                if (_perms.canEditContract) ...<Widget>[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: YanColors.primaryBlue,
                        foregroundColor: YanColors.white,
                      ),
                      onPressed: () => showContractEditorSheet(context, c),
                      icon: const Icon(CupertinoIcons.pencil, size: 16),
                      label: const Text('Shartnomani tahrirlash'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_perms.canViewFinance) ...<Widget>[
            const SizedBox(height: 12),
            _buildBalanceCard(c),
          ],
          const SizedBox(height: 12),
          _buildAdditionalContractsCard(bundle),
        ],
      ),
    );
  }

  Widget _buildAdditionalContractsCard(CrmBundle bundle) {
    final c = bundle.contract;
    final items = bundle.additionalContracts;
    final caseById = <String, CrmCase>{
      for (final cs in bundle.cases) cs.id: cs,
    };

    return _CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      "Qo'shimcha shartnomalar (${items.length} ta)",
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      "Mijoz bilan tuzilgan qo'shimcha shartnoma, kelishuv va orderlar",
                      style: TextStyle(fontSize: 12, color: YanColors.mutedText),
                    ),
                  ],
                ),
              ),
              if (_perms.canEditContract)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: YanColors.primaryBlue,
                    foregroundColor: YanColors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    textStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => showAdditionalContractEditorSheet(
                    context,
                    contract: c,
                    cases: bundle.cases,
                  ),
                  icon: const Icon(CupertinoIcons.add, size: 15),
                  label: const Text("Qo'shish"),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (items.isEmpty)
            const Text(
              "Hozircha qo'shimcha shartnoma biriktirilmagan.",
              style: TextStyle(fontSize: 13, color: YanColors.mutedText),
            )
          else
            ...items.map((ac) {
              final linkedCase = ac.caseId != null ? caseById[ac.caseId!] : null;
              final statusColor = ac.status == 'Yakunlangan'
                  ? YanColors.successGreen
                  : ac.status == 'Bekor qilingan'
                      ? YanColors.destructiveRed
                      : YanColors.primaryBlue;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: YanColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: YanColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${ac.agreementType} • № ${ac.contractNumber.isNotEmpty ? ac.contractNumber : "Raqamsiz"}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: YanColors.primaryNavy,
                            ),
                          ),
                        ),
                        _StatusPill(label: ac.status, color: statusColor),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (linkedCase != null)
                      _KvRow(
                        'Tegishli ish',
                        '${linkedCase.displayLabel}${linkedCase.caseNumber.isNotEmpty ? ' • № ${linkedCase.caseNumber}' : ''}',
                      ),
                    if (ac.contractDate != null)
                      _KvRow(
                        'Sana',
                        '${formatCrmDate(ac.contractDate)}${ac.deadlineDate != null ? ' — ${formatCrmDate(ac.deadlineDate)}' : ''}',
                      ),
                    if (ac.orderNumber.isNotEmpty)
                      _KvRow('Order №', ac.orderNumber),
                    if (ac.amount > 0 && _perms.canViewFinance)
                      _KvRow(
                        'Summa',
                        formatMoney(ac.amount, ac.currency),
                      ),
                    if (ac.subject.isNotEmpty) _KvRow('Izoh', ac.subject),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: <Widget>[
                        if (ac.hasAttachment)
                          OutlinedButton.icon(
                            onPressed: () async => _showSnack(
                              await CrmRepository.instance.openFile(
                                storagePath: ac.filePath,
                                fileName: ac.fileName,
                              ),
                            ),
                            icon: const Icon(CupertinoIcons.eye, size: 15),
                            label: Text(
                              ac.fileSize > 0
                                  ? "Ko'rish (${formatCrmFileSize(ac.fileSize)})"
                                  : "Ko'rish",
                            ),
                          ),
                        if (_perms.canEditContract)
                          IconButton(
                            icon: const Icon(
                              CupertinoIcons.pencil,
                              size: 18,
                              color: YanColors.primaryBlue,
                            ),
                            onPressed: () => showAdditionalContractEditorSheet(
                              context,
                              contract: c,
                              cases: bundle.cases,
                              existing: ac,
                            ),
                          ),
                        if (_perms.canDeleteContract)
                          IconButton(
                            icon: const Icon(
                              CupertinoIcons.trash,
                              size: 18,
                              color: YanColors.destructiveRed,
                            ),
                            onPressed: () async => _showSnack(
                              await CrmRepository.instance
                                  .deleteAdditionalContract(c.id, ac.id),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildBalanceCard(CrmContract c) {
    return _CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            "Moliyaviy holat",
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: YanColors.primaryNavy,
            ),
          ),
          const SizedBox(height: 10),
          _KvRow('Shartnoma summasi', formatMoney(c.contractAmount, c.currency)),
          _KvRow("Jami to'langan", formatMoney(c.totalPaid, c.currency),
              valueColor: YanColors.successGreen),
          _KvRow(
            'Qoldiq qarzdorlik',
            formatMoney(c.remainingDebt, c.currency),
            valueColor: c.remainingDebt > 0
                ? YanColors.destructiveRed
                : YanColors.successGreen,
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: c.paymentProgress,
              minHeight: 8,
              backgroundColor: YanColors.lightBlue,
              valueColor: const AlwaysStoppedAnimation<Color>(
                YanColors.successGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 2: ISHLARIM (MODULE 2 — 3-DARAJALI: 1-ish, 2-ish -> Case_Actions)
  // --------------------------------------------------------------------------
  Widget _buildCasesTab(CrmBundle bundle) {
    final c = bundle.contract;
    if (bundle.cases.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          if (_perms.canCreateOrEditCase)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: YanColors.primaryBlue,
                  foregroundColor: YanColors.white,
                ),
                onPressed: () => showCaseEditorSheet(
                  context,
                  contractId: c.id,
                  nextCaseIndex: 1,
                ),
                icon: const Icon(CupertinoIcons.add),
                label: const Text("1-ishni qo'shish"),
              ),
            ),
          const _EmptyState(
            icon: CupertinoIcons.briefcase,
            text: "Hozircha sud yoki tergov ishlari kiritilmagan.",
          ),
        ],
      );
    }

    final selectedCase = bundle.cases.firstWhere(
      (cs) => cs.id == _selectedCaseId,
      orElse: () => bundle.cases.first,
    );
    final actions = bundle.caseActions
        .where((a) => a.caseId == selectedCase.id)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        // Level 2 selector chips (1-ish, 2-ish, ...)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final cs in bundle.cases) ...<Widget>[
                ChoiceChip(
                  selected: cs.id == selectedCase.id,
                  label: Text(
                    '${cs.displayLabel}${cs.caseNumber.isNotEmpty ? ' • ${cs.caseNumber}' : ''}',
                  ),
                  selectedColor: YanColors.primaryNavy,
                  labelStyle: TextStyle(
                    color: cs.id == selectedCase.id
                        ? YanColors.white
                        : YanColors.primaryNavy,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                  onSelected: (_) => setState(() => _selectedCaseId = cs.id),
                ),
                const SizedBox(width: 8),
              ],
              if (_perms.canCreateOrEditCase)
                ActionChip(
                  avatar: const Icon(CupertinoIcons.add, size: 16),
                  label: const Text("Yangi ish"),
                  onPressed: () => showCaseEditorSheet(
                    context,
                    contractId: c.id,
                    nextCaseIndex: bundle.cases.length + 1,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Fixed Case Header Card
        _CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _StatusPill(
                    label: selectedCase.displayLabel,
                    color: YanColors.primaryNavy,
                  ),
                  const SizedBox(width: 6),
                  _StatusPill(
                    label: selectedCase.caseStatus,
                    color: selectedCase.caseStatus == 'Yakunlangan'
                        ? YanColors.successGreen
                        : YanColors.primaryBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      selectedCase.caseNumber.isNotEmpty
                          ? '№ ${selectedCase.caseNumber}'
                          : selectedCase.caseType,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (selectedCase.orderNumber.isNotEmpty ||
                  selectedCase.orderDate != null)
                _KvRow(
                  'Order № / sana',
                  '${selectedCase.orderNumber.isNotEmpty ? '№ ${selectedCase.orderNumber}' : '—'}${selectedCase.orderDate != null ? ' (${formatCrmDate(selectedCase.orderDate!)})' : ''}',
                ),
              _KvRow('Ish turi', selectedCase.caseType),
              if (selectedCase.courtName.isNotEmpty)
                _KvRow('Asosiy sud / Organ', selectedCase.courtName),
              if (selectedCase.opponentName.isNotEmpty)
                _KvRow('Qarshi taraf', selectedCase.opponentName),
              if (selectedCase.prosecutorName.isNotEmpty)
                _KvRow('Prokuror', selectedCase.prosecutorName),
              if (selectedCase.additionalParties.isNotEmpty)
                _KvRow("Qo'shimcha taraflar", selectedCase.additionalParties),
              if (selectedCase.assigneeName.isNotEmpty)
                _KvRow("Mas'ul ijrochi", selectedCase.assigneeName),
              if (selectedCase.caseSummary.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  selectedCase.caseSummary,
                  style: const TextStyle(
                    fontSize: 13,
                    color: YanColors.mutedText,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => CaseProgressStepperPage(
                              advocateId: c.advocateId ?? '',
                              clientId: c.clientId ?? '',
                              peerName: c.clientName,
                              caseTitle:
                                  '${selectedCase.displayLabel} ${selectedCase.caseNumber}'
                                      .trim(),
                              isAdvocate: _perms.isStaff,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(
                          CupertinoIcons.list_bullet_below_rectangle,
                          size: 16),
                      label: const Text('Bosqichlar'),
                    ),
                  ),
                  if (_perms.canCreateOrEditCase)
                    IconButton(
                      icon: const Icon(CupertinoIcons.pencil,
                          color: YanColors.primaryBlue),
                      onPressed: () => showCaseEditorSheet(
                        context,
                        contractId: c.id,
                        nextCaseIndex: selectedCase.caseIndex,
                        existing: selectedCase,
                      ),
                    ),
                  if (_perms.canDeleteCase)
                    IconButton(
                      icon: const Icon(CupertinoIcons.trash,
                          color: YanColors.destructiveRed),
                      onPressed: () async => _showSnack(
                        await CrmRepository.instance
                            .deleteCase(c.id, selectedCase.id),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Level 3: Case_Actions Header + Add Button
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Protsessual harakatlar (Instansiyalar)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: YanColors.primaryNavy,
                ),
              ),
            ),
            if (_perms.canCreateOrEditCase)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: YanColors.primaryBlue,
                  foregroundColor: YanColors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () => showCaseActionEditorSheet(
                  context,
                  contractId: c.id,
                  caseId: selectedCase.id,
                  nextOrder: actions.length + 1,
                ),
                icon: const Icon(CupertinoIcons.add, size: 16),
                label: const Text('Yangi harakat'),
              ),
          ],
        ),
        const SizedBox(height: 10),

        if (actions.isEmpty)
          const _EmptyState(
            icon: CupertinoIcons.doc_text_search,
            text: "Ushbu ish bo'yicha harakatlar hali kiritilmagan.",
          ),

        for (final a in actions) ...<Widget>[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        a.tegishliInstansiya,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                    ),
                    _StatusPill(
                      label: a.natijasi.isNotEmpty
                          ? a.natijasi
                          : 'Belgilanmagan',
                      color: a.natijasi == 'Ijobiy'
                          ? YanColors.successGreen
                          : (a.natijasi == "Ko'rib chiqilmoqda"
                              ? const Color(0xFFD97706)
                              : YanColors.destructiveRed),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (a.tayyorlanganHujjat.isNotEmpty)
                  _KvRow('Hujjat', a.tayyorlanganHujjat),
                if (a.mazmuni.isNotEmpty) _KvRow('Mazmuni', a.mazmuni),
                if (a.topshirilganVaqti != null)
                  _KvRow(
                      'Topshirilgan', formatCrmDate(a.topshirilganVaqti!)),
                if (a.dedline != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: <Widget>[
                        const SizedBox(
                          width: 120,
                          child: Text(
                            'Dedline',
                            style: TextStyle(
                              fontSize: 12,
                              color: YanColors.mutedText,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: a.deadlineAlertLevel == 'red'
                                ? const Color(0xFFFEF2F2)
                                : (a.deadlineAlertLevel == 'yellow'
                                    ? const Color(0xFFFFFBEB)
                                    : const Color(0xFFF1F5F9)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            formatCrmDate(a.dedline!),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: a.deadlineAlertLevel == 'red'
                                  ? YanColors.destructiveRed
                                  : (a.deadlineAlertLevel == 'yellow'
                                      ? const Color(0xFFD97706)
                                      : YanColors.primaryNavy),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (a.izoh.isNotEmpty) _KvRow('Izoh / Reja', a.izoh),
                if (a.sudlovTarkibiSudya.isNotEmpty)
                  _KvRow('Sudya', a.sudlovTarkibiSudya),
                if (_perms.canViewInternalCaseFields &&
                    (a.sudKotibi.isNotEmpty ||
                        a.telRaqami.isNotEmpty)) ...<Widget>[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E6),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFFD580)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (a.sudKotibi.isNotEmpty)
                          _KvRow('Sud kotibi', a.sudKotibi),
                        if (a.telRaqami.isNotEmpty)
                          _KvRow('Tel raqami', a.telRaqami),
                      ],
                    ),
                  ),
                ],
                if (_perms.canCreateOrEditCase || _perms.canDeleteCase)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      if (_perms.canCreateOrEditCase)
                        IconButton(
                          icon: const Icon(CupertinoIcons.pencil,
                              size: 18, color: YanColors.primaryBlue),
                          onPressed: () => showCaseActionEditorSheet(
                            context,
                            contractId: c.id,
                            caseId: selectedCase.id,
                            nextOrder: a.actionOrder,
                            existing: a,
                          ),
                        ),
                      if (_perms.canDeleteCase)
                        IconButton(
                          icon: const Icon(CupertinoIcons.trash,
                              size: 18, color: YanColors.destructiveRed),
                          onPressed: () async => _showSnack(
                            await CrmRepository.instance
                                .deleteCaseAction(c.id, a.id),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 3: SUD KUNLARI (MODULE 3)
  // --------------------------------------------------------------------------
  Widget _buildHearingsTab(CrmBundle bundle) {
    final c = bundle.contract;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        if (_perms.canManageHearings)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: YanColors.primaryBlue,
                foregroundColor: YanColors.white,
              ),
              onPressed: () => showHearingEditorSheet(
                context,
                contractId: c.id,
                cases: bundle.cases,
              ),
              icon: const Icon(CupertinoIcons.calendar_badge_plus),
              label: const Text("Sud / tergov sanasini qo'shish"),
            ),
          ),
        if (bundle.hearings.isEmpty)
          const _EmptyState(
            icon: CupertinoIcons.calendar,
            text: "Rejalashtirilgan sud yoki tergov majlislari yo'q.",
          ),
        for (final h in bundle.hearings) ...<Widget>[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(CupertinoIcons.clock_fill,
                        size: 16, color: YanColors.primaryBlue),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        h.timeRangeLabel,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                    ),
                    _StatusPill(
                      label: h.status,
                      color: h.status == 'Rejalashtirilgan'
                          ? YanColors.primaryBlue
                          : (h.status == "Bo'lib o'tdi"
                              ? YanColors.successGreen
                              : Colors.orange),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _KvRow('Tadbir turi', h.eventType),
                if (h.locationOrLink.isNotEmpty)
                  _KvRow('Manzil / Zal', h.locationOrLink),
                if (h.participantName.isNotEmpty)
                  _KvRow("Mas'ul", h.participantName),
                if (h.resultSummary.isNotEmpty)
                  _KvRow('Natija', h.resultSummary),
                if (h.nextHearingDatetime != null)
                  _KvRow(
                    'Keyingi majlis',
                    formatCrmDateTime(h.nextHearingDatetime),
                  ),
                if (_perms.canManageHearings)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      IconButton(
                        icon: const Icon(CupertinoIcons.pencil,
                            size: 18, color: YanColors.primaryBlue),
                        onPressed: () => showHearingEditorSheet(
                          context,
                          contractId: c.id,
                          cases: bundle.cases,
                          existing: h,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.trash,
                            size: 18, color: YanColors.destructiveRed),
                        onPressed: () async => _showSnack(
                          await CrmRepository.instance
                              .deleteHearing(c.id, h.id),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 4: HUJJATLAR (MODULES 4, 5, 7 + CLIENT MODULE 5 UPLOAD)
  // --------------------------------------------------------------------------
  Widget _buildDocumentsTab(CrmBundle bundle) {
    final c = bundle.contract;
    final catDocs =
        bundle.documents.where((d) => d.category == _docFilter).toList();
    final filtered = _docCaseFilter == '__general__'
        ? catDocs.where((d) => d.caseId == null || d.caseId!.isEmpty).toList()
        : _docCaseFilter.isNotEmpty
            ? catDocs.where((d) => d.caseId == _docCaseFilter).toList()
            : catDocs;
    final canAddHere = _perms.canUploadStaffDocs ||
        (_perms.canUploadClientOpis && _docFilter == CrmDocCategory.submitted);

    return Column(
      children: <Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: CrmDocCategory.values.map((cat) {
              final selected = _docFilter == cat;
              final count =
                  bundle.documents.where((d) => d.category == cat).length;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('${cat.label} ($count)'),
                  selected: selected,
                  onSelected: (_) => setState(() => _docFilter = cat),
                ),
              );
            }).toList(),
          ),
        ),
        if (bundle.cases.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: DropdownButtonFormField<String>(
              value: (_docCaseFilter == '__general__' ||
                      bundle.cases.any((cs) => cs.id == _docCaseFilter))
                  ? _docCaseFilter
                  : '',
              isExpanded: true,
              decoration: InputDecoration(
                labelText: "Ish bo'yicha saralash",
                isDense: true,
                filled: true,
                fillColor: YanColors.white,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: YanColors.border),
                ),
              ),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(
                  value: '',
                  child: Text('Barcha ishlar (${catDocs.length})'),
                ),
                ...bundle.cases.map(
                  (cs) => DropdownMenuItem<String>(
                    value: cs.id,
                    child: Text(
                      '${cs.displayLabel} • ${cs.caseNumber.isNotEmpty ? '№ ${cs.caseNumber}' : 'Raqamsiz'} (${cs.caseType})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const DropdownMenuItem<String>(
                  value: '__general__',
                  child: Text('Umumiy (ish biriktirilmagan)'),
                ),
              ],
              onChanged: (v) => setState(() => _docCaseFilter = v ?? ''),
            ),
          ),
        if (canAddHere)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: YanColors.primaryBlue,
                  foregroundColor: YanColors.white,
                ),
                onPressed: () => showDocumentEditorSheet(
                  context,
                  contractId: c.id,
                  category: _docFilter,
                  isClientUpload: _perms.isClient,
                  cases: bundle.cases,
                  clientName: c.clientName,
                  caseCode: c.caseCode,
                  initialCaseId: (_docCaseFilter.isNotEmpty &&
                          _docCaseFilter != '__general__')
                      ? _docCaseFilter
                      : _selectedCaseId,
                ),
                icon: const Icon(CupertinoIcons.cloud_upload),
                label: Text(
                  _perms.isClient
                      ? "Advokatga hujjat topshirish (+)"
                      : "${_docFilter.label} qo'shish",
                ),
              ),
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? const _EmptyState(
                  icon: CupertinoIcons.doc_text,
                  text: "Ushbu bo'limda hali hujjatlar yo'q.",
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _buildDocCard(bundle, filtered[i]),
                ),
        ),
      ],
    );
  }

  Widget _buildDocCard(CrmBundle bundle, CrmDocument d) {
    final alert = d.deadlineAlertLevel;
    final canClientEditOwn =
        _perms.isClient && d.submittedByClient && !d.staffConfirmed;

    Color? alertColor;
    String? alertText;
    if (_perms.isStaff) {
      if (alert == CrmDeadlineAlertLevel.overdue) {
        alertColor = YanColors.destructiveRed;
        alertText = "Muddati o'tgan!";
      } else if (alert == CrmDeadlineAlertLevel.red) {
        alertColor = YanColors.destructiveRed;
        alertText = 'Muddatga ${d.daysRemaining} kun qoldi';
      } else if (alert == CrmDeadlineAlertLevel.yellow) {
        alertColor = const Color(0xFFD97706);
        alertText = 'Muddatga ${d.daysRemaining} kun qoldi';
      }
    }

    return _CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  d.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: YanColors.primaryNavy,
                  ),
                ),
              ),
              if (d.category == CrmDocCategory.submitted && !d.staffConfirmed)
                const _StatusPill(
                  label: 'Tasdiqlash kutilmoqda',
                  color: Color(0xFFD97706),
                ),
              if (alertColor != null && alertText != null)
                _StatusPill(label: alertText, color: alertColor),
            ],
          ),
          const SizedBox(height: 6),
          () {
            CrmCase? linkedCase;
            if (d.caseId != null && d.caseId!.isNotEmpty) {
              for (final cs in bundle.cases) {
                if (cs.id == d.caseId) {
                  linkedCase = cs;
                  break;
                }
              }
            }
            return _StatusPill(
              label: linkedCase != null
                  ? '${linkedCase.displayLabel} • ${linkedCase.caseNumber.isNotEmpty ? '№ ${linkedCase.caseNumber}' : 'Raqamsiz'} (${linkedCase.caseType})'
                  : 'Umumiy shartnoma',
              color: linkedCase != null
                  ? YanColors.primaryBlue
                  : YanColors.mutedText,
            );
          }(),
          if (d.summary.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(d.summary, style: const TextStyle(color: YanColors.mutedText)),
          ],
          const SizedBox(height: 6),
          if (d.recipient.isNotEmpty) _KvRow('Kimga', d.recipient),
          if (d.sender.isNotEmpty) _KvRow('Kimdan', d.sender),
          if (d.docNumber.isNotEmpty) _KvRow('Hujjat №', d.docNumber),
          if (d.deliveryMethod.isNotEmpty)
            _KvRow('Yuborish usuli', d.deliveryMethod),
          if (d.resultStatus.isNotEmpty) _KvRow('Natija', d.resultStatus),
          if (d.copyType.isNotEmpty) _KvRow('Nusxa turi', d.copyType),
          if (d.returnDate != null)
            _KvRow('Qaytarilgan sana', formatCrmDate(d.returnDate)),
          if (d.requiredAction.isNotEmpty)
            _KvRow('Bajarish lozim', d.requiredAction),
          if (d.incomingStatus.isNotEmpty) _KvRow('Holati', d.incomingStatus),
          if (d.deadlineDate != null)
            _KvRow('Muddat (Deadline)', formatCrmDate(d.deadlineDate)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              if (d.hasAttachment) ...<Widget>[
                OutlinedButton.icon(
                  onPressed: () async => _showSnack(
                    await CrmRepository.instance.openFile(
                      storagePath: d.filePath,
                      fileName: d.fileName,
                    ),
                  ),
                  icon: const Icon(CupertinoIcons.eye, size: 16),
                  label: Text(
                    d.fileSize > 0
                        ? "Ko'rish (${formatCrmFileSize(d.fileSize)})"
                        : "Ko'rish",
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async => _showSnack(
                    await CrmRepository.instance.shareFile(
                      storagePath: d.filePath,
                      fileName: d.fileName,
                    ),
                  ),
                  icon: const Icon(CupertinoIcons.share, size: 16),
                  label: const Text('Ulashish'),
                ),
              ],
              if (_perms.isStaff && !d.staffConfirmed)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: YanColors.successGreen,
                    foregroundColor: YanColors.white,
                  ),
                  onPressed: () async => _showSnack(
                    await CrmRepository.instance
                        .confirmClientDocument(d.contractId, d.id),
                  ),
                  icon: const Icon(CupertinoIcons.checkmark_alt, size: 16),
                  label: const Text('Tasdiqlash'),
                ),
              if (_perms.canUploadStaffDocs || canClientEditOwn)
                IconButton(
                  icon: const Icon(CupertinoIcons.pencil,
                      size: 18, color: YanColors.primaryBlue),
                  onPressed: () => showDocumentEditorSheet(
                    context,
                    contractId: d.contractId,
                    category: d.category,
                    isClientUpload: _perms.isClient,
                    existing: d,
                    cases: bundle.cases,
                    clientName: bundle.contract.clientName,
                    caseCode: bundle.contract.caseCode,
                  ),
                ),
              if (_perms.canDeleteStaffDocs || canClientEditOwn)
                IconButton(
                  icon: const Icon(CupertinoIcons.trash,
                      size: 18, color: YanColors.destructiveRed),
                  onPressed: () async => _showSnack(
                    await CrmRepository.instance.deleteDocument(d),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 5: MOLIYA (MODULES 8 & 9 — HIDDEN FOR ASSISTANT)
  // --------------------------------------------------------------------------
  Widget _buildFinanceTab(CrmBundle bundle) {
    final c = bundle.contract;
    final items = bundle.transactions
        .where((t) => _showExpenseTab ? t.isExpense : t.isIncome)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildBalanceCard(c),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(value: false, label: Text("Kirim (To'lovlar)")),
            ButtonSegment<bool>(value: true, label: Text('Chiqim (Xarajatlar)')),
          ],
          selected: <bool>{_showExpenseTab},
          onSelectionChanged: (s) => setState(() => _showExpenseTab = s.first),
        ),
        if (_perms.canManageFinance) ...<Widget>[
          const SizedBox(height: 10),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: YanColors.primaryBlue,
              foregroundColor: YanColors.white,
            ),
            onPressed: () => showTransactionEditorSheet(
              context,
              contractId: c.id,
              txType: _showExpenseTab ? 'expense' : 'income',
              defaultCurrency: c.currency,
              availableCases: bundle.cases,
            ),
            icon: const Icon(CupertinoIcons.add),
            label: Text(
              _showExpenseTab
                  ? "Yangi xarajat qo'shish"
                  : "Yangi to'lov qo'shish",
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (items.isEmpty)
          _EmptyState(
            icon: CupertinoIcons.money_dollar_circle,
            text: _showExpenseTab
                ? "Xarajatlar hali kiritilmagan."
                : "To'lovlar hali kiritilmagan.",
          ),
        for (final tx in items) ...<Widget>[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        formatMoney(tx.amount, tx.currency),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: tx.isIncome
                              ? YanColors.successGreen
                              : YanColors.primaryNavy,
                        ),
                      ),
                    ),
                    Text(
                      formatCrmDate(tx.txDate),
                      style: const TextStyle(
                        fontSize: 12,
                        color: YanColors.mutedText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (tx.caseId != null &&
                    bundle.cases.any((cs) => cs.id == tx.caseId))
                  _KvRow(
                    'Tegishli ish',
                    () {
                      final cs = bundle.cases
                          .firstWhere((x) => x.id == tx.caseId);
                      return '${cs.displayLabel}${cs.caseNumber.isNotEmpty ? ' • ${cs.caseNumber}' : ''}';
                    }(),
                  ),
                if (tx.expenseCategory.isNotEmpty)
                  _KvRow('Xarajat turi', tx.expenseCategory),
                if (tx.paymentMethod.isNotEmpty)
                  _KvRow("To'lov usuli", tx.paymentMethod),
                if (tx.isExpense)
                  _KvRow(
                    'Kimning hisobidan',
                    tx.isPaidByClient ? 'Mijoz hisobidan' : 'Firma hisobidan',
                  ),
                if (tx.note.isNotEmpty) _KvRow('Izoh', tx.note),
                Row(
                  children: <Widget>[
                    if (tx.hasReceipt)
                      TextButton.icon(
                        onPressed: () async => _showSnack(
                          await CrmRepository.instance.openFile(
                            storagePath: tx.receiptFilePath,
                            fileName: tx.receiptFileName,
                          ),
                        ),
                        icon: const Icon(CupertinoIcons.doc_text, size: 16),
                        label: const Text('Chekni ochish'),
                      ),
                    const Spacer(),
                    if (_perms.canManageFinance) ...<Widget>[
                      IconButton(
                        icon: const Icon(CupertinoIcons.pencil,
                            size: 18, color: YanColors.primaryBlue),
                        onPressed: () => showTransactionEditorSheet(
                          context,
                          contractId: c.id,
                          txType: tx.txType,
                          defaultCurrency: c.currency,
                          availableCases: bundle.cases,
                          existing: tx,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.trash,
                            size: 18, color: YanColors.destructiveRed),
                        onPressed: () async => _showSnack(
                          await CrmRepository.instance.deleteTransaction(tx),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

// ----------------------------------------------------------------------------
// SHARED UI ATOMS
// ----------------------------------------------------------------------------
class _CardBox extends StatelessWidget {
  const _CardBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: YanColors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: YanColors.border),
      ),
      child: child,
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _KvRow extends StatelessWidget {
  const _KvRow(this.label, this.value, {this.valueColor});
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: YanColors.subtleText),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: valueColor ?? YanColors.primaryNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, size: 42, color: YanColors.subtleText),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: YanColors.mutedText),
          ),
        ],
      ),
    );
  }
}
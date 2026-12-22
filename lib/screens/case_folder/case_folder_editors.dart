import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../models/crm_models.dart';
import '../../services/crm_repository.dart';
import '../../shared/user_profile.dart';

// ============================================================================
// YAN360 Legal CRM — Role-Adaptive CRUD Bottom Sheets (Modules 1–9)
// Place at: lib/screens/case_folder/case_folder_editors.dart
// ============================================================================

String formatCrmDate(DateTime? dt) {
  if (dt == null) return '—';
  final d = dt.day.toString().padLeft(2, '0');
  final m = dt.month.toString().padLeft(2, '0');
  return '$d.$m.${dt.year}';
}

String formatCrmDateTime(DateTime? dt) {
  if (dt == null) return '—';
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${formatCrmDate(dt)} • $hh:$mm';
}

String formatMoney(double amount, String currency) {
  final rounded = amount.round();
  final sign = rounded < 0 ? '-' : '';
  final s = rounded.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
    buf.write(s[i]);
  }
  return '$sign${buf.toString()} $currency';
}

InputDecoration _crmInputDecoration(String label, {String? hint}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: YanColors.background,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: YanColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: YanColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: YanColors.primaryBlue, width: 1.5),
    ),
  );
}

Future<DateTime?> _pickDate(BuildContext context, DateTime? initial) async {
  return showDatePicker(
    context: context,
    initialDate: initial ?? DateTime.now(),
    firstDate: DateTime(2015),
    lastDate: DateTime(2035),
  );
}

Future<DateTime?> _pickDateTime(BuildContext context, DateTime? initial) async {
  final base = initial ?? DateTime.now().add(const Duration(days: 1));
  final d = await _pickDate(context, base);
  if (d == null || !context.mounted) return null;
  final t = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(base),
  );
  if (t == null) return DateTime(d.year, d.month, d.day, 10, 0);
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({
    required this.title,
    required this.child,
    this.saving = false,
    required this.onSave,
    this.saveLabel = 'Saqlash',
  });

  final String title;
  final Widget child;
  final bool saving;
  final VoidCallback onSave;
  final String saveLabel;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: YanColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 12, 18, bottom + 18),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: YanColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle_fill,
                        color: YanColors.subtleText),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              child,
              const SizedBox(height: 18),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: YanColors.primaryBlue,
                    foregroundColor: YanColors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: saving ? null : onSave,
                  child: saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: YanColors.white,
                          ),
                        )
                      : Text(
                          saveLabel,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DatePickerTile extends StatelessWidget {
  const _DatePickerTile({
    required this.label,
    required this.valueText,
    required this.onTap,
    this.onClear,
  });

  final String label;
  final String valueText;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: YanColors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: YanColors.border),
        ),
        child: Row(
          children: <Widget>[
            const Icon(CupertinoIcons.calendar,
                size: 18, color: YanColors.primaryBlue),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label,
                      style: const TextStyle(
                          fontSize: 11, color: YanColors.subtleText)),
                  const SizedBox(height: 2),
                  Text(valueText,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: YanColors.primaryNavy)),
                ],
              ),
            ),
            if (onClear != null)
              GestureDetector(
                onTap: onClear,
                child: const Icon(CupertinoIcons.clear_circled,
                    size: 18, color: YanColors.subtleText),
              ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 1. MODULE 1 EDITOR: CONTRACT & ORDER PDF
// ----------------------------------------------------------------------------
Future<void> showContractEditorSheet(
  BuildContext context,
  CrmContract contract,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ContractEditorSheet(contract: contract),
  );
}

class _ContractEditorSheet extends StatefulWidget {
  const _ContractEditorSheet({required this.contract});
  final CrmContract contract;

  @override
  State<_ContractEditorSheet> createState() => _ContractEditorSheetState();
}

class _ContractEditorSheetState extends State<_ContractEditorSheet> {
  late final TextEditingController _clientName =
      TextEditingController(text: widget.contract.clientName);
  late final TextEditingController _contractNum =
      TextEditingController(text: widget.contract.contractNumber);
  late final TextEditingController _orderNum =
      TextEditingController(text: widget.contract.orderNumber);
  late final TextEditingController _summary =
      TextEditingController(text: widget.contract.disputeSummary);
  late final TextEditingController _amount = TextEditingController(
    text: widget.contract.contractAmount > 0
        ? widget.contract.contractAmount.toStringAsFixed(0)
        : '',
  );

  late String _status = CrmCatalogs.contractStatuses.contains(widget.contract.status)
      ? widget.contract.status
      : CrmCatalogs.contractStatuses.first;
  late String _currency = CrmCatalogs.currencies.contains(widget.contract.currency)
      ? widget.contract.currency
      : 'UZS';
  late DateTime? _contractDate = widget.contract.contractDate;
  late DateTime? _orderDate = widget.contract.orderDate;
  late DateTime? _startDate = widget.contract.startDate;
  late DateTime? _deadlineDate = widget.contract.deadlineDate;
  late String _orderFileName = widget.contract.orderFileName;
  late String _orderFilePath = widget.contract.orderFilePath;
  PlatformFile? _pickedOrder;
  bool _saving = false;

  Future<void> _pickOrderPdf() async {
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const <String>['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _pickedOrder = res.files.first;
        _orderFileName = res.files.first.name;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    String path = _orderFilePath;
    String fname = _orderFileName;

    if (_pickedOrder != null) {
      final uploaded = await CrmRepository.instance.uploadFile(
        contractId: widget.contract.id,
        category: 'order',
        fileName: _pickedOrder!.name,
        bytes: _pickedOrder!.bytes,
        file: _pickedOrder!.path != null ? File(_pickedOrder!.path!) : null,
      );
      if (uploaded != null) {
        path = uploaded.path;
        fname = uploaded.fileName;
      }
    }

    final updated = CrmContract(
      id: widget.contract.id,
      caseCode: widget.contract.caseCode,
      linkId: widget.contract.linkId,
      clientId: widget.contract.clientId,
      advocateId: widget.contract.advocateId,
      assistantId: widget.contract.assistantId,
      clientName: _clientName.text.trim(),
      contractNumber: _contractNum.text.trim(),
      contractDate: _contractDate,
      orderNumber: _orderNum.text.trim(),
      orderDate: _orderDate,
      orderFileName: fname,
      orderFilePath: path,
      disputeSummary: _summary.text.trim(),
      startDate: _startDate,
      deadlineDate: _deadlineDate,
      status: _status,
      contractAmount: double.tryParse(_amount.text.replaceAll(' ', '')) ?? 0,
      currency: _currency,
    );

    final err = await CrmRepository.instance.updateContract(updated);
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'Shartnoma va ish pasporti',
      saving: _saving,
      onSave: _save,
      child: Column(
        children: <Widget>[
          TextField(
            controller: _clientName,
            decoration: _crmInputDecoration('Ishonch bildiruvchi (Mijoz)'),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _contractNum,
                  decoration: _crmInputDecoration('Shartnoma raqami'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _status,
                  decoration: _crmInputDecoration('Holati'),
                  items: CrmCatalogs.contractStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _status = v ?? _status),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _DatePickerTile(
                  label: 'Tuzilgan sana',
                  valueText: formatCrmDate(_contractDate),
                  onTap: () async {
                    final d = await _pickDate(context, _contractDate);
                    if (d != null) setState(() => _contractDate = d);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DatePickerTile(
                  label: 'Yakunlash muddati',
                  valueText: formatCrmDate(_deadlineDate),
                  onTap: () async {
                    final d = await _pickDate(context, _deadlineDate);
                    if (d != null) setState(() => _deadlineDate = d);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: _crmInputDecoration('Shartnoma summasi'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _currency,
                  decoration: _crmInputDecoration('Valyuta'),
                  items: CrmCatalogs.currencies
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 'UZS'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _orderNum,
                  decoration: _crmInputDecoration('Order raqami'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DatePickerTile(
                  label: 'Order sanasi',
                  valueText: formatCrmDate(_orderDate),
                  onTap: () async {
                    final d = await _pickDate(context, _orderDate);
                    if (d != null) setState(() => _orderDate = d);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _pickOrderPdf,
            icon: const Icon(CupertinoIcons.paperclip),
            label: Text(
              _orderFileName.isEmpty
                  ? 'Order faylini biriktirish (PDF/JPG)'
                  : 'Order: $_orderFileName',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _summary,
            maxLines: 3,
            decoration: _crmInputDecoration('Nizo haqida (qisqacha mohiyati)'),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 2. MODULE 2 EDITOR: CASE DETAILS (`1-ish`, `2-ish`...)
// ----------------------------------------------------------------------------
Future<void> showCaseEditorSheet(
  BuildContext context, {
  required String contractId,
  required int nextCaseIndex,
  CrmCase? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CaseEditorSheet(
      contractId: contractId,
      nextCaseIndex: nextCaseIndex,
      existing: existing,
    ),
  );
}

class _CaseEditorSheet extends StatefulWidget {
  const _CaseEditorSheet({
    required this.contractId,
    required this.nextCaseIndex,
    this.existing,
  });

  final String contractId;
  final int nextCaseIndex;
  final CrmCase? existing;

  @override
  State<_CaseEditorSheet> createState() => _CaseEditorSheetState();
}

class _CaseEditorSheetState extends State<_CaseEditorSheet> {
  late final TextEditingController _caseNum =
      TextEditingController(text: widget.existing?.caseNumber ?? '');
  late final TextEditingController _orderNum =
      TextEditingController(text: widget.existing?.orderNumber ?? '');
  late final TextEditingController _addParties =
      TextEditingController(text: widget.existing?.additionalParties ?? '');
  late DateTime? _orderDate = widget.existing?.orderDate;
  late String _caseStatus =
      CrmCatalogs.caseStatuses.contains(widget.existing?.caseStatus)
          ? widget.existing!.caseStatus
          : CrmCatalogs.caseStatuses.first;
  late final TextEditingController _court =
      TextEditingController(text: widget.existing?.courtName ?? '');
  late final TextEditingController _judge =
      TextEditingController(text: widget.existing?.judgeName ?? '');
  late final TextEditingController _secName =
      TextEditingController(text: widget.existing?.courtSecretaryName ?? '');
  late final TextEditingController _secPhone =
      TextEditingController(text: widget.existing?.courtSecretaryPhone ?? '');
  late final TextEditingController _opponent =
      TextEditingController(text: widget.existing?.opponentName ?? '');
  late final TextEditingController _prosecutor =
      TextEditingController(text: widget.existing?.prosecutorName ?? '');
  late final TextEditingController _summary =
      TextEditingController(text: widget.existing?.caseSummary ?? '');
  late final TextEditingController _nextInternal =
      TextEditingController(text: widget.existing?.nextActionInternal ?? '');
  late final TextEditingController _assignee = TextEditingController(
    text: widget.existing?.assigneeName.isNotEmpty == true
        ? widget.existing!.assigneeName
        : userProfile.value.displayName,
  );

  late String _caseType =
      CrmCatalogs.caseTypes.contains(widget.existing?.caseType)
          ? widget.existing!.caseType
          : CrmCatalogs.caseTypes[1];
  late String _stage =
      CrmCatalogs.stageStatuses.contains(widget.existing?.stageStatus)
          ? widget.existing!.stageStatus
          : CrmCatalogs.stageStatuses.first;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final item = CrmCase(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      caseIndex: widget.existing?.caseIndex ?? widget.nextCaseIndex,
      caseNumber: _caseNum.text.trim(),
      orderNumber: _orderNum.text.trim(),
      orderDate: _orderDate,
      caseStatus: _caseStatus,
      courtName: _court.text.trim(),
      caseType: _caseType,
      judgeName: _judge.text.trim(),
      courtSecretaryName: _secName.text.trim(),
      courtSecretaryPhone: _secPhone.text.trim(),
      opponentName: _opponent.text.trim(),
      caseSummary: _summary.text.trim(),
      prosecutorName: _prosecutor.text.trim(),
      additionalParties: _addParties.text.trim(),
      stageStatus: _stage,
      nextActionInternal: _nextInternal.text.trim(),
      assigneeName: _assignee.text.trim(),
      caseProgressKey: widget.existing?.caseProgressKey ?? '',
    );

    final err = await CrmRepository.instance.saveCase(
      item,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final idx = widget.existing?.caseIndex ?? widget.nextCaseIndex;
    return _SheetFrame(
      title: widget.existing == null ? 'Yangi ish ($idx-ish)' : '$idx-ish tahrirlash',
      saving: _saving,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _caseNum,
                  decoration: _crmInputDecoration('Rasmiy ish raqami'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  value: _caseStatus,
                  decoration: _crmInputDecoration('Ish holati'),
                  items: CrmCatalogs.caseStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) =>
                      setState(() => _caseStatus = v ?? _caseStatus),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _orderNum,
                  decoration: _crmInputDecoration('Order №'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DatePickerTile(
                  label: 'Order sanasi',
                  valueText: _orderDate != null ? formatCrmDate(_orderDate!) : 'Tanlang',
                  onTap: () async {
                    final d = await _pickDate(context, _orderDate ?? DateTime.now());
                    if (d != null) setState(() => _orderDate = d);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _court,
            decoration: _crmInputDecoration('Sud yoki davlat organi nomi'),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _caseType,
                  decoration: _crmInputDecoration('Ish turi'),
                  items: CrmCatalogs.caseTypes
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _caseType = v ?? _caseType),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _stage,
                  decoration: _crmInputDecoration('Instansiya'),
                  items: CrmCatalogs.stageStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _stage = v ?? _stage),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _judge,
            decoration: _crmInputDecoration('Sudya / Tergovchi F.I.Sh.'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _opponent,
            decoration: _crmInputDecoration("Qarshi taraf (Da'vogar / Javobgar)"),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _prosecutor,
            decoration: _crmInputDecoration('Prokuror'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _addParties,
            decoration: _crmInputDecoration("Qo'shimcha taraflar"),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _summary,
            maxLines: 2,
            decoration: _crmInputDecoration('Ish mazmuni'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _assignee,
            decoration: _crmInputDecoration("Ijrochi (mas'ul xodim)"),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFFD580)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(CupertinoIcons.lock_fill,
                        size: 14, color: Color(0xFFB45309)),
                    SizedBox(width: 6),
                    Text(
                      "Ichki maydonlar (mijozga ko'rinmaydi)",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _secName,
                  decoration: _crmInputDecoration('Sud kotibi F.I.Sh.'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _secPhone,
                  keyboardType: TextInputType.phone,
                  decoration: _crmInputDecoration('Sud kotibi telefoni'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _nextInternal,
                  maxLines: 2,
                  decoration:
                      _crmInputDecoration('Keyingi harakat (ichki strategiya)'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 2B. LEVEL 3 EDITOR: CASE_ACTIONS (INSTANSIYALAR VA HARAKATLAR)
// ----------------------------------------------------------------------------
Future<void> showCaseActionEditorSheet(
  BuildContext context, {
  required String contractId,
  required String caseId,
  required int nextOrder,
  CrmCaseAction? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CaseActionEditorSheet(
      contractId: contractId,
      caseId: caseId,
      nextOrder: nextOrder,
      existing: existing,
    ),
  );
}

class _CaseActionEditorSheet extends StatefulWidget {
  const _CaseActionEditorSheet({
    required this.contractId,
    required this.caseId,
    required this.nextOrder,
    this.existing,
  });

  final String contractId;
  final String caseId;
  final int nextOrder;
  final CrmCaseAction? existing;

  @override
  State<_CaseActionEditorSheet> createState() => _CaseActionEditorSheetState();
}

class _CaseActionEditorSheetState extends State<_CaseActionEditorSheet> {
  late final TextEditingController _instansiya = TextEditingController(
    text: widget.existing?.tegishliInstansiya ?? '',
  );
  late final TextEditingController _hujjat = TextEditingController(
    text: widget.existing?.tayyorlanganHujjat ?? '',
  );
  late final TextEditingController _mazmuni = TextEditingController(
    text: widget.existing?.mazmuni ?? '',
  );
  late final TextEditingController _izoh = TextEditingController(
    text: widget.existing?.izoh ?? '',
  );
  late final TextEditingController _sudya = TextEditingController(
    text: widget.existing?.sudlovTarkibiSudya ?? '',
  );
  late final TextEditingController _kotib = TextEditingController(
    text: widget.existing?.sudKotibi ?? '',
  );
  late final TextEditingController _tel = TextEditingController(
    text: widget.existing?.telRaqami ?? '',
  );

  late DateTime? _topshirilgan = widget.existing?.topshirilganVaqti;
  late DateTime? _dedline = widget.existing?.dedline;
  late String _natijasi =
      CrmCatalogs.actionResults.contains(widget.existing?.natijasi)
          ? widget.existing!.natijasi
          : '';
  bool _saving = false;

  Future<void> _save() async {
    if (_instansiya.text.trim().isEmpty || _hujjat.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Instansiya va tayyorlangan hujjatni kiriting.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final item = CrmCaseAction(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      caseId: widget.caseId,
      actionOrder: widget.existing?.actionOrder ?? widget.nextOrder,
      tegishliInstansiya: _instansiya.text.trim(),
      tayyorlanganHujjat: _hujjat.text.trim(),
      mazmuni: _mazmuni.text.trim(),
      topshirilganVaqti: _topshirilgan,
      dedline: _dedline,
      natijasi: _natijasi,
      izoh: _izoh.text.trim(),
      sudlovTarkibiSudya: _sudya.text.trim(),
      sudKotibi: _kotib.text.trim(),
      telRaqami: _tel.text.trim(),
    );

    final err = await CrmRepository.instance.saveCaseAction(
      item,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: widget.existing == null
          ? "Yangi harakat / instansiya qo'shish"
          : 'Harakatni tahrirlash',
      saving: _saving,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _instansiya,
            decoration: _crmInputDecoration('Tegishli instansiya (Sud / Organ) *'),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: CrmCatalogs.actionCourts.map((c) {
              return ActionChip(
                label: Text(c, style: const TextStyle(fontSize: 11)),
                onPressed: () => setState(() => _instansiya.text = c),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _hujjat,
            decoration: _crmInputDecoration('Tayyorlangan hujjat *'),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: CrmCatalogs.actionDocTypes.map((d) {
              return ActionChip(
                label: Text(d, style: const TextStyle(fontSize: 11)),
                onPressed: () => setState(() => _hujjat.text = d),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _mazmuni,
            maxLines: 2,
            decoration: _crmInputDecoration('Mazmuni'),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _DatePickerTile(
                  label: 'Topshirilgan vaqti',
                  valueText: _topshirilgan != null
                      ? formatCrmDate(_topshirilgan!)
                      : 'Tanlang',
                  onTap: () async {
                    final d = await _pickDate(
                        context, _topshirilgan ?? DateTime.now());
                    if (d != null) setState(() => _topshirilgan = d);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DatePickerTile(
                  label: 'Dedline',
                  valueText:
                      _dedline != null ? formatCrmDate(_dedline!) : 'Tanlang',
                  onTap: () async {
                    final d =
                        await _pickDate(context, _dedline ?? DateTime.now());
                    if (d != null) setState(() => _dedline = d);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _natijasi,
            decoration: _crmInputDecoration('Natijasi'),
            items: const <DropdownMenuItem<String>>[
              DropdownMenuItem(value: '', child: Text('Belgilanmagan')),
              DropdownMenuItem(
                  value: "Ko'rib chiqilmoqda",
                  child: Text("Ko'rib chiqilmoqda")),
              DropdownMenuItem(value: 'Ijobiy', child: Text('Ijobiy')),
              DropdownMenuItem(
                  value: 'Rad qilingan', child: Text('Rad qilingan')),
            ],
            onChanged: (v) => setState(() => _natijasi = v ?? ''),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _izoh,
            maxLines: 2,
            decoration: _crmInputDecoration('Izoh / Reja'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _sudya,
            decoration: _crmInputDecoration('Sudlov tarkibi / Sudya'),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFFD580)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(CupertinoIcons.lock_fill,
                        size: 14, color: Color(0xFFB45309)),
                    SizedBox(width: 6),
                    Text(
                      "Ichki ma'lumotlar (mijozga ko'rinmaydi)",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _kotib,
                  decoration: _crmInputDecoration('Sud kotibi'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _tel,
                  keyboardType: TextInputType.phone,
                  decoration: _crmInputDecoration('Tel raqami'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 3. MODULE 3 EDITOR: HEARINGS (WITH AUTO-PROMPT FOR NEXT HEARING)
// ----------------------------------------------------------------------------
Future<void> showHearingEditorSheet(
  BuildContext context, {
  required String contractId,
  required List<CrmCase> cases,
  CrmHearing? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _HearingEditorSheet(
      contractId: contractId,
      cases: cases,
      existing: existing,
    ),
  );
}

class _HearingEditorSheet extends StatefulWidget {
  const _HearingEditorSheet({
    required this.contractId,
    required this.cases,
    this.existing,
  });

  final String contractId;
  final List<CrmCase> cases;
  final CrmHearing? existing;

  @override
  State<_HearingEditorSheet> createState() => _HearingEditorSheetState();
}

class _HearingEditorSheetState extends State<_HearingEditorSheet> {
  late final TextEditingController _location =
      TextEditingController(text: widget.existing?.locationOrLink ?? '');
  late final TextEditingController _participant = TextEditingController(
    text: widget.existing?.participantName.isNotEmpty == true
        ? widget.existing!.participantName
        : userProfile.value.displayName,
  );
  late final TextEditingController _result =
      TextEditingController(text: widget.existing?.resultSummary ?? '');

  late String? _caseId = widget.existing?.caseId ??
      (widget.cases.isNotEmpty ? widget.cases.first.id : null);
  late DateTime _hearingDt =
      widget.existing?.hearingDatetime ?? DateTime.now().add(const Duration(days: 1));
  late DateTime? _hearingEndDt = widget.existing?.hearingEndDatetime;
  late DateTime? _nextHearingDt = widget.existing?.nextHearingDatetime;
  late String _eventType =
      CrmCatalogs.hearingEventTypes.contains(widget.existing?.eventType)
          ? widget.existing!.eventType
          : CrmCatalogs.hearingEventTypes[1];
  late String _status =
      CrmCatalogs.hearingStatuses.contains(widget.existing?.status)
          ? widget.existing!.status
          : CrmCatalogs.hearingStatuses.first;
  bool _saving = false;

  Future<void> _save() async {
    if (_hearingEndDt != null && !_hearingEndDt!.isAfter(_hearingDt)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Tugash vaqti boshlanish vaqtidan keyin bo'lishi kerak."),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final item = CrmHearing(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      caseId: _caseId,
      hearingDatetime: _hearingDt,
      hearingEndDatetime: _hearingEndDt,
      locationOrLink: _location.text.trim(),
      eventType: _eventType,
      participantName: _participant.text.trim(),
      resultSummary: _result.text.trim(),
      nextHearingDatetime: _nextHearingDt,
      status: _status,
    );

    final err = await CrmRepository.instance.saveHearing(
      item,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }

    // TZ auto-prompt: if Next Hearing Date is entered, offer to create next row
    final hadNextBefore = widget.existing?.nextHearingDatetime;
    if (_nextHearingDt != null && _nextHearingDt != hadNextBefore) {
      final createNext = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Keyingi majlis yaratilsinmi?'),
          content: Text(
            '${formatCrmDateTime(_nextHearingDt)} sanasi uchun taqvimga avtomatik yangi qator qo‘shilsinmi?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Yo‘q'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Ha, qo‘shish'),
            ),
          ],
        ),
      );
      if (createNext == true) {
        await CrmRepository.instance.saveHearing(
          CrmHearing(
            id: '',
            contractId: widget.contractId,
            caseId: _caseId,
            hearingDatetime: _nextHearingDt!,
            locationOrLink: _location.text.trim(),
            eventType: _eventType,
            participantName: _participant.text.trim(),
            status: 'Rejalashtirilgan',
          ),
          isNew: true,
        );
      }
    }

    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: widget.existing == null
          ? 'Yangi sud / tergov sanasi'
          : 'Majlisni tahrirlash',
      saving: _saving,
      onSave: _save,
      child: Column(
        children: <Widget>[
          if (widget.cases.isNotEmpty) ...<Widget>[
            DropdownButtonFormField<String>(
              value: _caseId,
              decoration: _crmInputDecoration('Tegishli ish'),
              items: widget.cases
                  .map((c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(
                          '${c.displayLabel} ${c.caseNumber.isNotEmpty ? "• ${c.caseNumber}" : ""}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _caseId = v),
            ),
            const SizedBox(height: 10),
          ],
          _DatePickerTile(
            label: 'Boshlanish vaqti *',
            valueText: formatCrmDateTime(_hearingDt),
            onTap: () async {
              final dt = await _pickDateTime(context, _hearingDt);
              if (dt != null) setState(() => _hearingDt = dt);
            },
          ),
          const SizedBox(height: 10),
          _DatePickerTile(
            label: 'Tugash vaqti (ixtiyoriy)',
            valueText: _hearingEndDt != null
                ? formatCrmDateTime(_hearingEndDt)
                : 'Avtomatik +2 soat',
            onTap: () async {
              final dt = await _pickDateTime(
                context,
                _hearingEndDt ?? _hearingDt.add(const Duration(hours: 2)),
              );
              if (dt != null) setState(() => _hearingEndDt = dt);
            },
            onClear: _hearingEndDt != null
                ? () => setState(() => _hearingEndDt = null)
                : null,
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: YanColors.lightBlue,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: YanColors.border),
            ),
            child: const Text(
              "Ushbu vaqt oralig'ida mijozlar konsultatsiya band qila olmaydi. Tugash vaqti kiritilmasa, avtomatik 2 soat yopiladi.",
              style: TextStyle(fontSize: 11.5, color: YanColors.primaryNavy),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _eventType,
                  decoration: _crmInputDecoration('Tadbir turi'),
                  items: CrmCatalogs.hearingEventTypes
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _eventType = v ?? _eventType),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _status,
                  decoration: _crmInputDecoration('Holati'),
                  items: CrmCatalogs.hearingStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _status = v ?? _status),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _location,
            decoration: _crmInputDecoration('Sud manzili, zal yoki Zoom/VKA havolasi'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _participant,
            decoration: _crmInputDecoration("Ishtirok etuvchi mas'ul"),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _result,
            maxLines: 2,
            decoration: _crmInputDecoration('Natija / Qisqacha bayon'),
          ),
          const SizedBox(height: 10),
          _DatePickerTile(
            label: 'Keyingi majlis sanasi (ixtiyoriy)',
            valueText: formatCrmDateTime(_nextHearingDt),
            onTap: () async {
              final dt = await _pickDateTime(context, _nextHearingDt);
              if (dt != null) setState(() => _nextHearingDt = dt);
            },
            onClear: _nextHearingDt != null
                ? () => setState(() => _nextHearingDt = null)
                : null,
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 4. MODULES 4, 5, 7 EDITOR: DOCUMENTS (STAFF CRUD + CLIENT MODULE 5 UPLOAD)
// ----------------------------------------------------------------------------
Future<void> showDocumentEditorSheet(
  BuildContext context, {
  required String contractId,
  required CrmDocCategory category,
  required bool isClientUpload,
  CrmDocument? existing,
  List<CrmCase> cases = const <CrmCase>[],
  String clientName = '',
  String caseCode = '',
  String? initialCaseId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DocumentEditorSheet(
      contractId: contractId,
      category: category,
      isClientUpload: isClientUpload,
      existing: existing,
      cases: cases,
      clientName: clientName,
      caseCode: caseCode,
      initialCaseId: initialCaseId,
    ),
  );
}

class _DocumentEditorSheet extends StatefulWidget {
  const _DocumentEditorSheet({
    required this.contractId,
    required this.category,
    required this.isClientUpload,
    this.existing,
    this.cases = const <CrmCase>[],
    this.clientName = '',
    this.caseCode = '',
    this.initialCaseId,
  });

  final String contractId;
  final CrmDocCategory category;
  final bool isClientUpload;
  final CrmDocument? existing;
  final List<CrmCase> cases;
  final String clientName;
  final String caseCode;
  final String? initialCaseId;

  @override
  State<_DocumentEditorSheet> createState() => _DocumentEditorSheetState();
}

class _DocumentEditorSheetState extends State<_DocumentEditorSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.existing?.title ?? '');
  late final TextEditingController _summary =
      TextEditingController(text: widget.existing?.summary ?? '');
  late final TextEditingController _sender =
      TextEditingController(text: widget.existing?.sender ?? '');
  late final TextEditingController _recipient =
      TextEditingController(text: widget.existing?.recipient ?? '');
  late final TextEditingController _docNum =
      TextEditingController(text: widget.existing?.docNumber ?? '');
  late final TextEditingController _importance =
      TextEditingController(text: widget.existing?.importance ?? '');
  late final TextEditingController _reqAction =
      TextEditingController(text: widget.existing?.requiredAction ?? '');

  late DateTime? _docDate = widget.existing?.docDate ?? DateTime.now();
  late DateTime? _receivedDate = widget.existing?.receivedDate ?? DateTime.now();
  late DateTime? _deadlineDate = widget.existing?.deadlineDate;
  late DateTime? _returnDate = widget.existing?.returnDate;

  late String _deliveryMethod =
      CrmCatalogs.deliveryMethods.contains(widget.existing?.deliveryMethod)
          ? widget.existing!.deliveryMethod
          : CrmCatalogs.deliveryMethods.first;
  late String _resultStatus =
      CrmCatalogs.preparedResultStatuses.contains(widget.existing?.resultStatus)
          ? widget.existing!.resultStatus
          : CrmCatalogs.preparedResultStatuses.first;
  late String _copyType =
      CrmCatalogs.copyTypes.contains(widget.existing?.copyType)
          ? widget.existing!.copyType
          : (widget.isClientUpload ? 'Elektron (PDF)' : CrmCatalogs.copyTypes.first);
  late String _incomingStatus =
      CrmCatalogs.incomingStatuses.contains(widget.existing?.incomingStatus)
          ? widget.existing!.incomingStatus
          : CrmCatalogs.incomingStatuses.first;

  late String? _selectedCaseId = () {
    final existingId = widget.existing?.caseId;
    if (existingId != null &&
        existingId.isNotEmpty &&
        widget.cases.any((cs) => cs.id == existingId)) {
      return existingId;
    }
    final initId = widget.initialCaseId;
    if (widget.existing == null &&
        initId != null &&
        initId.isNotEmpty &&
        widget.cases.any((cs) => cs.id == initId)) {
      return initId;
    }
    if (widget.existing == null && widget.cases.length == 1) {
      return widget.cases.first.id;
    }
    return null;
  }();

  PlatformFile? _pickedFile;
  late String _fileName = widget.existing?.fileName ?? '';
  late String _filePath = widget.existing?.filePath ?? '';
  late int _fileSize = widget.existing?.fileSize ?? 0;
  bool _saving = false;

  Future<void> _pickFile() async {
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const <String>['pdf', 'docx', 'doc', 'jpg', 'jpeg', 'png'],
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _pickedFile = res.files.first;
        _fileName = res.files.first.name;
        _fileSize = res.files.first.size;
      });
    }
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hujjat nomini kiriting.')),
      );
      return;
    }
    setState(() => _saving = true);

    String path = _filePath;
    String fname = _fileName;
    int fsize = _fileSize;

    if (_pickedFile != null) {
      final uploaded = await CrmRepository.instance.uploadFile(
        contractId: widget.contractId,
        category: widget.category.dbValue,
        fileName: _pickedFile!.name,
        bytes: _pickedFile!.bytes,
        file: _pickedFile!.path != null ? File(_pickedFile!.path!) : null,
      );
      if (uploaded != null) {
        path = uploaded.path;
        fname = uploaded.fileName;
        fsize = uploaded.size;
      }
    }

    final doc = CrmDocument(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      caseId: _selectedCaseId,
      category: widget.category,
      title: _title.text.trim(),
      summary: _summary.text.trim(),
      sender: _sender.text.trim(),
      recipient: _recipient.text.trim(),
      docNumber: _docNum.text.trim(),
      docDate: _docDate,
      receivedDate: _receivedDate,
      deadlineDate: _deadlineDate,
      deliveryMethod:
          widget.category == CrmDocCategory.prepared ? _deliveryMethod : '',
      resultStatus:
          widget.category == CrmDocCategory.prepared ? _resultStatus : '',
      copyType: widget.category == CrmDocCategory.submitted ? _copyType : '',
      importance: _importance.text.trim(),
      returnDate: _returnDate,
      submittedByClient: widget.isClientUpload ||
          (widget.existing?.submittedByClient ?? false),
      staffConfirmed: widget.isClientUpload
          ? false
          : (widget.existing?.staffConfirmed ?? true),
      requiredAction: _reqAction.text.trim(),
      incomingStatus:
          widget.category == CrmDocCategory.incoming ? _incomingStatus : '',
      fileName: fname,
      filePath: path,
      fileSize: fsize,
    );

    final err = await CrmRepository.instance.saveDocument(
      doc,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final titleText = widget.isClientUpload
        ? 'Advokatga hujjat topshirish'
        : '${widget.category.label} — ${widget.existing == null ? "yangi" : "tahrirlash"}';
    return _SheetFrame(
      title: titleText,
      saving: _saving,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!widget.isClientUpload &&
              (widget.clientName.isNotEmpty || widget.cases.isNotEmpty)) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: YanColors.lightBlue,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: YanColors.border,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (widget.clientName.isNotEmpty)
                    Text(
                      'Mijoz: ${widget.clientName}${widget.caseCode.isNotEmpty ? ' (${widget.caseCode})' : ''}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  if (widget.cases.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String?>(
                      value: _selectedCaseId,
                      isExpanded: true,
                      decoration: _crmInputDecoration(
                        "Qaysi ish bo'yicha biriktirilmoqda? (Sud ishi)",
                      ),
                      items: <DropdownMenuItem<String?>>[
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text("Umumiy (shartnoma bo'yicha / barcha ishlar)"),
                        ),
                        ...widget.cases.map(
                          (cs) => DropdownMenuItem<String?>(
                            value: cs.id,
                            child: Text(
                              '${cs.displayLabel} • ${cs.caseNumber.isNotEmpty ? '№ ${cs.caseNumber}' : 'Raqamsiz'} (${cs.caseType})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(() => _selectedCaseId = v),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _title,
            decoration: _crmInputDecoration('Hujjat nomi / turi *'),
          ),
          if (widget.category == CrmDocCategory.incoming) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: CrmCatalogs.incomingDocTitles.map((t) {
                final selected = _title.text.trim().toLowerCase() == t.toLowerCase();
                return ChoiceChip(
                  label: Text(t, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  onSelected: (_) => setState(() => _title.text = t),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _summary,
            maxLines: 2,
            decoration: _crmInputDecoration('Qisqacha mazmuni'),
          ),
          const SizedBox(height: 10),
          if (widget.category == CrmDocCategory.prepared) ...<Widget>[
            TextField(
              controller: _recipient,
              decoration: _crmInputDecoration('Kimga (Qabul qiluvchi organ/shaxs)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _docNum,
              decoration: _crmInputDecoration('Chiqish ID / raqami'),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _deliveryMethod,
                    decoration: _crmInputDecoration('Yuborish usuli'),
                    items: CrmCatalogs.deliveryMethods
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _deliveryMethod = v ?? _deliveryMethod),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _resultStatus,
                    decoration: _crmInputDecoration('Natija holati'),
                    items: CrmCatalogs.preparedResultStatuses
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _resultStatus = v ?? _resultStatus),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _DatePickerTile(
              label: 'Javob / ijro muddati (3 kun / 1 kun ogohlantirish)',
              valueText: formatCrmDate(_deadlineDate),
              onTap: () async {
                final d = await _pickDate(context, _deadlineDate);
                if (d != null) setState(() => _deadlineDate = d);
              },
              onClear: _deadlineDate != null
                  ? () => setState(() => _deadlineDate = null)
                  : null,
            ),
          ],
          if (widget.category == CrmDocCategory.submitted) ...<Widget>[
            DropdownButtonFormField<String>(
              value: _copyType,
              decoration: _crmInputDecoration('Hujjat turi (Asl / Nusxa)'),
              items: CrmCatalogs.copyTypes
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) => setState(() => _copyType = v ?? _copyType),
            ),
            if (!widget.isClientUpload) ...<Widget>[
              const SizedBox(height: 10),
              TextField(
                controller: _importance,
                decoration: _crmInputDecoration('Ahamiyati (Dalillik kuchi)'),
              ),
              const SizedBox(height: 10),
              _DatePickerTile(
                label: 'Mijozga qaytarilgan sana',
                valueText: formatCrmDate(_returnDate),
                onTap: () async {
                  final d = await _pickDate(context, _returnDate);
                  if (d != null) setState(() => _returnDate = d);
                },
                onClear: _returnDate != null
                    ? () => setState(() => _returnDate = null)
                    : null,
              ),
            ],
          ],
          if (widget.category == CrmDocCategory.incoming) ...<Widget>[
            TextField(
              controller: _sender,
              decoration: _crmInputDecoration('Kimdan (Sud / Davlat organi)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _docNum,
              decoration: _crmInputDecoration('Hujjat №'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _reqAction,
              decoration: _crmInputDecoration('Bajarish lozim (Harakat)'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _incomingStatus,
              decoration: _crmInputDecoration('Holati'),
              items: CrmCatalogs.incomingStatuses
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) =>
                  setState(() => _incomingStatus = v ?? _incomingStatus),
            ),
            const SizedBox(height: 10),
            _DatePickerTile(
              label: 'Shikoyat / ijro muddati (Deadline)',
              valueText: formatCrmDate(_deadlineDate),
              onTap: () async {
                final d = await _pickDate(context, _deadlineDate);
                if (d != null) setState(() => _deadlineDate = d);
              },
              onClear: _deadlineDate != null
                  ? () => setState(() => _deadlineDate = null)
                  : null,
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pickFile,
            icon: const Icon(CupertinoIcons.cloud_upload),
            label: Text(
              _fileName.isEmpty
                  ? 'Fayl yuklash (PDF / DOCX / JPG / PNG)'
                  : 'Fayl: $_fileName',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 5. MODULE 6 EDITOR: PARTY / REKVIZITLAR
// ----------------------------------------------------------------------------
Future<void> showPartyEditorSheet(
  BuildContext context, {
  required String contractId,
  required bool isClientSelfEdit,
  CrmParty? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PartyEditorSheet(
      contractId: contractId,
      isClientSelfEdit: isClientSelfEdit,
      existing: existing,
    ),
  );
}

class _PartyEditorSheet extends StatefulWidget {
  const _PartyEditorSheet({
    required this.contractId,
    required this.isClientSelfEdit,
    this.existing,
  });

  final String contractId;
  final bool isClientSelfEdit;
  final CrmParty? existing;

  @override
  State<_PartyEditorSheet> createState() => _PartyEditorSheetState();
}

class _PartyEditorSheetState extends State<_PartyEditorSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.subjectName ?? '');
  late final TextEditingController _passport =
      TextEditingController(text: widget.existing?.passportOrStir ?? '');
  late final TextEditingController _pinfl =
      TextEditingController(text: widget.existing?.pinfl ?? '');
  late final TextEditingController _address =
      TextEditingController(text: widget.existing?.address ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: widget.existing?.phone ?? '');
  late final TextEditingController _bank =
      TextEditingController(text: widget.existing?.bankDetails ?? '');

  late String _status =
      CrmCatalogs.partyStatuses.contains(widget.existing?.partyStatus)
          ? widget.existing!.partyStatus
          : CrmCatalogs.partyStatuses.first;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final item = CrmParty(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      userId: widget.existing?.userId,
      subjectName: _name.text.trim(),
      partyStatus: widget.isClientSelfEdit ? 'Ishonch bildiruvchi' : _status,
      passportOrStir: _passport.text.trim(),
      pinfl: _pinfl.text.trim(),
      address: _address.text.trim(),
      phone: _phone.text.trim(),
      bankDetails: _bank.text.trim(),
    );
    final err = await CrmRepository.instance.saveParty(
      item,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: widget.isClientSelfEdit
          ? 'Mening rekvizitlarim'
          : (widget.existing == null ? 'Yangi ishtirokchi' : 'Rekvizit tahrirlash'),
      saving: _saving,
      onSave: _save,
      child: Column(
        children: <Widget>[
          TextField(
            controller: _name,
            decoration: _crmInputDecoration('F.I.Sh. / Yuridik shaxs nomi'),
          ),
          if (!widget.isClientSelfEdit) ...<Widget>[
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _status,
              decoration: _crmInputDecoration('Statusi'),
              items: CrmCatalogs.partyStatuses
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) => setState(() => _status = v ?? _status),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _passport,
                  decoration: _crmInputDecoration('Pasport / ID / STIR'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _pinfl,
                  keyboardType: TextInputType.number,
                  decoration: _crmInputDecoration('JSHSHIR (PINFL)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: _crmInputDecoration('Telefon raqami'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _address,
            decoration: _crmInputDecoration('Manzili'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bank,
            decoration: _crmInputDecoration('Bank rekvizitlari (H/r, MFO, Bank)'),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 6. MODULES 8 & 9 EDITOR: TRANSACTIONS (KIRIM / CHIQIM)
// ----------------------------------------------------------------------------
Future<void> showTransactionEditorSheet(
  BuildContext context, {
  required String contractId,
  required String txType, // 'income' | 'expense'
  required String defaultCurrency,
  List<CrmCase> availableCases = const <CrmCase>[],
  CrmTransaction? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _TransactionEditorSheet(
      contractId: contractId,
      txType: txType,
      defaultCurrency: defaultCurrency,
      availableCases: availableCases,
      existing: existing,
    ),
  );
}

class _TransactionEditorSheet extends StatefulWidget {
  const _TransactionEditorSheet({
    required this.contractId,
    required this.txType,
    required this.defaultCurrency,
    this.availableCases = const <CrmCase>[],
    this.existing,
  });

  final String contractId;
  final String txType;
  final String defaultCurrency;
  final List<CrmCase> availableCases;
  final CrmTransaction? existing;

  @override
  State<_TransactionEditorSheet> createState() =>
      _TransactionEditorSheetState();
}

class _TransactionEditorSheetState extends State<_TransactionEditorSheet> {
  late final TextEditingController _amount = TextEditingController(
    text: widget.existing != null
        ? widget.existing!.amount.toStringAsFixed(0)
        : '',
  );
  late final TextEditingController _note =
      TextEditingController(text: widget.existing?.note ?? '');

  late String? _selectedCaseId = widget.existing?.caseId;
  late DateTime _txDate = widget.existing?.txDate ?? DateTime.now();
  late String _currency = widget.existing?.currency ?? widget.defaultCurrency;
  late String _method = () {
    final opts = widget.txType == 'income'
        ? CrmCatalogs.incomePaymentMethods
        : CrmCatalogs.expensePaymentMethods;
    return opts.contains(widget.existing?.paymentMethod)
        ? widget.existing!.paymentMethod
        : opts.first;
  }();
  late String _expenseCategory =
      CrmCatalogs.expenseCategories.contains(widget.existing?.expenseCategory)
          ? widget.existing!.expenseCategory
          : CrmCatalogs.expenseCategories.first;
  late String _paidBy = widget.existing?.paidBy ?? 'client';

  PlatformFile? _pickedReceipt;
  late String _receiptName = widget.existing?.receiptFileName ?? '';
  late String _receiptPath = widget.existing?.receiptFilePath ?? '';
  bool _saving = false;

  Future<void> _pickReceipt() async {
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const <String>['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _pickedReceipt = res.files.first;
        _receiptName = res.files.first.name;
      });
    }
  }

  Future<void> _save() async {
    final amt = double.tryParse(_amount.text.replaceAll(' ', '')) ?? 0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Summani kiriting.')),
      );
      return;
    }
    setState(() => _saving = true);

    String rPath = _receiptPath;
    String rName = _receiptName;
    if (_pickedReceipt != null) {
      final up = await CrmRepository.instance.uploadFile(
        contractId: widget.contractId,
        category: 'receipts',
        fileName: _pickedReceipt!.name,
        bytes: _pickedReceipt!.bytes,
        file: _pickedReceipt!.path != null ? File(_pickedReceipt!.path!) : null,
      );
      if (up != null) {
        rPath = up.path;
        rName = up.fileName;
      }
    }

    final tx = CrmTransaction(
      id: widget.existing?.id ?? '',
      contractId: widget.contractId,
      caseId: _selectedCaseId,
      txType: widget.txType,
      amount: amt,
      currency: _currency,
      txDate: _txDate,
      paymentMethod: _method,
      expenseCategory: widget.txType == 'expense' ? _expenseCategory : '',
      paidBy: widget.txType == 'expense' ? _paidBy : 'client',
      receiptFileName: rName,
      receiptFilePath: rPath,
      note: _note.text.trim(),
    );

    final err = await CrmRepository.instance.saveTransaction(
      tx,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isIncome = widget.txType == 'income';
    final methodOptions = isIncome
        ? CrmCatalogs.incomePaymentMethods
        : CrmCatalogs.expensePaymentMethods;

    return _SheetFrame(
      title: isIncome ? "Yangi to'lov (Kirim)" : 'Yangi xarajat (Chiqim)',
      saving: _saving,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (widget.availableCases.isNotEmpty) ...<Widget>[
            DropdownButtonFormField<String?>(
              value: widget.availableCases.any((c) => c.id == _selectedCaseId)
                  ? _selectedCaseId
                  : null,
              decoration: _crmInputDecoration('Tegishli ish (Ixtiyoriy)'),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text("Umumiy shartnoma bo'yicha"),
                ),
                ...widget.availableCases.map(
                  (cs) => DropdownMenuItem<String?>(
                    value: cs.id,
                    child: Text(
                      '${cs.caseIndex}-ish${cs.caseNumber.isNotEmpty ? ' • ${cs.caseNumber}' : ''}',
                    ),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _selectedCaseId = v),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: _crmInputDecoration('Summa *'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _currency,
                  decoration: _crmInputDecoration('Valyuta'),
                  items: CrmCatalogs.currencies
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 'UZS'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _DatePickerTile(
            label: isIncome ? "To'lov sanasi" : 'Xarajat sanasi',
            valueText: formatCrmDate(_txDate),
            onTap: () async {
              final d = await _pickDate(context, _txDate);
              if (d != null) setState(() => _txDate = d);
            },
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _method,
            decoration: _crmInputDecoration("To'lov usuli"),
            items: methodOptions
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                .toList(),
            onChanged: (v) => setState(() => _method = v ?? _method),
          ),
          if (!isIncome) ...<Widget>[
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _expenseCategory,
              decoration: _crmInputDecoration('Xarajat turi'),
              items: CrmCatalogs.expenseCategories
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) =>
                  setState(() => _expenseCategory = v ?? _expenseCategory),
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(
                  value: 'client',
                  label: Text('Mijoz hisobidan'),
                ),
                ButtonSegment<String>(
                  value: 'firm',
                  label: Text('Firma hisobidan'),
                ),
              ],
              selected: <String>{_paidBy},
              onSelectionChanged: (set) => setState(() => _paidBy = set.first),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            maxLines: 2,
            decoration: _crmInputDecoration('Izoh'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _pickReceipt,
            icon: const Icon(CupertinoIcons.doc_text),
            label: Text(
              _receiptName.isEmpty
                  ? 'Chek / kvitansiya yuklash (PDF/JPG)'
                  : 'Chek: $_receiptName',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 7. MODULE 1B EDITOR: ADDITIONAL CONTRACTS / ADDENDA
// ----------------------------------------------------------------------------
Future<void> showAdditionalContractEditorSheet(
  BuildContext context, {
  required CrmContract contract,
  required List<CrmCase> cases,
  CrmAdditionalContract? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AdditionalContractEditorSheet(
      contract: contract,
      cases: cases,
      existing: existing,
    ),
  );
}

class _AdditionalContractEditorSheet extends StatefulWidget {
  const _AdditionalContractEditorSheet({
    required this.contract,
    required this.cases,
    this.existing,
  });

  final CrmContract contract;
  final List<CrmCase> cases;
  final CrmAdditionalContract? existing;

  @override
  State<_AdditionalContractEditorSheet> createState() =>
      _AdditionalContractEditorSheetState();
}

class _AdditionalContractEditorSheetState
    extends State<_AdditionalContractEditorSheet> {
  late final TextEditingController _number =
      TextEditingController(text: widget.existing?.contractNumber ?? '');
  late final TextEditingController _orderNum =
      TextEditingController(text: widget.existing?.orderNumber ?? '');
  late final TextEditingController _subject =
      TextEditingController(text: widget.existing?.subject ?? '');
  late final TextEditingController _amount = TextEditingController(
    text: (widget.existing?.amount ?? 0) > 0
        ? widget.existing!.amount.toStringAsFixed(0)
        : '',
  );

  late String _agreementType = CrmCatalogs.additionalContractTypes
          .contains(widget.existing?.agreementType)
      ? widget.existing!.agreementType
      : CrmCatalogs.additionalContractTypes.first;
  late String _status = CrmCatalogs.additionalContractStatuses
          .contains(widget.existing?.status)
      ? widget.existing!.status
      : CrmCatalogs.additionalContractStatuses.first;
  late String _currency =
      CrmCatalogs.currencies.contains(widget.existing?.currency)
          ? widget.existing!.currency
          : widget.contract.currency;
  late String? _caseId = (widget.existing?.caseId != null &&
          widget.cases.any((cs) => cs.id == widget.existing!.caseId))
      ? widget.existing!.caseId
      : null;

  late DateTime? _contractDate = widget.existing?.contractDate ?? DateTime.now();
  late DateTime? _deadlineDate = widget.existing?.deadlineDate;

  PlatformFile? _pickedFile;
  late String _fileName = widget.existing?.fileName ?? '';
  late String _filePath = widget.existing?.filePath ?? '';
  late int _fileSize = widget.existing?.fileSize ?? 0;
  bool _saving = false;

  Future<void> _pickFile() async {
    final res = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: const <String>[
        'pdf',
        'docx',
        'doc',
        'jpg',
        'jpeg',
        'png',
      ],
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _pickedFile = res.files.first;
        _fileName = res.files.first.name;
        _fileSize = res.files.first.size;
      });
    }
  }

  Future<void> _save() async {
    if (_number.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Shartnoma raqamini kiriting.")),
      );
      return;
    }
    setState(() => _saving = true);

    String path = _filePath;
    String fname = _fileName;
    int fsize = _fileSize;

    if (_pickedFile != null) {
      final uploaded = await CrmRepository.instance.uploadFile(
        contractId: widget.contract.id,
        category: 'additional_contracts',
        fileName: _pickedFile!.name,
        bytes: _pickedFile!.bytes,
        file: _pickedFile!.path != null ? File(_pickedFile!.path!) : null,
      );
      if (uploaded != null) {
        path = uploaded.path;
        fname = uploaded.fileName;
        fsize = uploaded.size;
      }
    }

    final parsedAmount = double.tryParse(
          _amount.text.replaceAll(RegExp(r'[^0-9.]'), ''),
        ) ??
        0;

    final item = CrmAdditionalContract(
      id: widget.existing?.id ?? '',
      contractId: widget.contract.id,
      caseId: _caseId,
      agreementType: _agreementType,
      contractNumber: _number.text.trim(),
      contractDate: _contractDate,
      deadlineDate: _deadlineDate,
      orderNumber: _orderNum.text.trim(),
      subject: _subject.text.trim(),
      amount: parsedAmount,
      currency: _currency,
      status: _status,
      fileName: fname,
      filePath: path,
      fileSize: fsize,
    );

    final err = await CrmRepository.instance.saveAdditionalContract(
      item,
      isNew: widget.existing == null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _number.dispose();
    _orderNum.dispose();
    _subject.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: widget.existing == null
          ? "Qo'shimcha shartnoma biriktirish"
          : "Qo'shimcha shartnomani tahrirlash",
      saving: _saving,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          DropdownButtonFormField<String>(
            value: _agreementType,
            decoration: _crmInputDecoration('Shartnoma turi *'),
            items: CrmCatalogs.additionalContractTypes
                .map((s) => DropdownMenuItem<String>(value: s, child: Text(s)))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _agreementType = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _number,
            decoration: _crmInputDecoration('Shartnoma № * (masalan: 93/1)'),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _DatePickerTile(
                  label: 'Tuzilgan sana',
                  valueText: formatCrmDate(_contractDate),
                  onTap: () async {
                    final d = await _pickDate(context, _contractDate);
                    if (d != null) setState(() => _contractDate = d);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DatePickerTile(
                  label: 'Muddat',
                  valueText: formatCrmDate(_deadlineDate),
                  onTap: () async {
                    final d = await _pickDate(context, _deadlineDate);
                    if (d != null) setState(() => _deadlineDate = d);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _amount,
                  keyboardType: TextInputType.number,
                  decoration: _crmInputDecoration('Summa'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _currency,
                  decoration: _crmInputDecoration('Valyuta'),
                  items: CrmCatalogs.currencies
                      .map((s) =>
                          DropdownMenuItem<String>(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _currency = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _orderNum,
                  decoration: _crmInputDecoration('Order №'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _status,
                  decoration: _crmInputDecoration('Holati'),
                  items: CrmCatalogs.additionalContractStatuses
                      .map((s) =>
                          DropdownMenuItem<String>(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _status = v);
                  },
                ),
              ),
            ],
          ),
          if (widget.cases.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              value: _caseId,
              isExpanded: true,
              decoration: _crmInputDecoration('Tegishli sud ishi (ixtiyoriy)'),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text("Umumiy (barcha ishlar bo'yicha)"),
                ),
                ...widget.cases.map(
                  (cs) => DropdownMenuItem<String?>(
                    value: cs.id,
                    child: Text(
                      '${cs.displayLabel} • ${cs.caseNumber.isNotEmpty ? '№ ${cs.caseNumber}' : 'Raqamsiz'} (${cs.caseType})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _caseId = v),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _subject,
            maxLines: 2,
            decoration: _crmInputDecoration('Shartnoma predmeti / izoh'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pickFile,
            icon: const Icon(CupertinoIcons.paperclip),
            label: Text(
              _fileName.isNotEmpty
                  ? 'Tanlangan: $_fileName'
                  : 'Shartnoma faylini biriktirish (PDF / DOCX / JPG)',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
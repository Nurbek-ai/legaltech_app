import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/crm_models.dart';
import '../shared/user_profile.dart';

// ============================================================================
// YAN360 Legal CRM — Unified Supabase Repository (9 Modules + Storage + Realtime)
// Place at: lib/services/crm_repository.dart
// ============================================================================

class CrmBundle {
  const CrmBundle({
    required this.contract,
    this.additionalContracts = const <CrmAdditionalContract>[],
    this.cases = const <CrmCase>[],
    this.caseActions = const <CrmCaseAction>[],
    this.hearings = const <CrmHearing>[],
    this.documents = const <CrmDocument>[],
    this.parties = const <CrmParty>[],
    this.transactions = const <CrmTransaction>[],
    this.isLoading = false,
  });

  final CrmContract contract;
  final List<CrmAdditionalContract> additionalContracts;
  final List<CrmCase> cases;
  final List<CrmCaseAction> caseActions;
  final List<CrmHearing> hearings;
  final List<CrmDocument> documents;
  final List<CrmParty> parties;
  final List<CrmTransaction> transactions;
  final bool isLoading;

  CrmBundle copyWith({
    CrmContract? contract,
    List<CrmAdditionalContract>? additionalContracts,
    List<CrmCase>? cases,
    List<CrmCaseAction>? caseActions,
    List<CrmHearing>? hearings,
    List<CrmDocument>? documents,
    List<CrmParty>? parties,
    List<CrmTransaction>? transactions,
    bool? isLoading,
  }) {
    return CrmBundle(
      contract: contract ?? this.contract,
      additionalContracts: additionalContracts ?? this.additionalContracts,
      cases: cases ?? this.cases,
      caseActions: caseActions ?? this.caseActions,
      hearings: hearings ?? this.hearings,
      documents: documents ?? this.documents,
      parties: parties ?? this.parties,
      transactions: transactions ?? this.transactions,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class CrmRepository {
  CrmRepository._();
  static final CrmRepository instance = CrmRepository._();

  static const String storageBucket = 'crm_case_files';

  final ValueNotifier<List<CrmContract>> contracts =
      ValueNotifier<List<CrmContract>>(const <CrmContract>[]);
  final ValueNotifier<List<CrmHearing>> allUpcomingHearings =
      ValueNotifier<List<CrmHearing>>(const <CrmHearing>[]);

  final Map<String, ValueNotifier<CrmBundle?>> _bundles =
      <String, ValueNotifier<CrmBundle?>>{};
  final Map<String, RealtimeChannel> _channels = <String, RealtimeChannel>{};

  SupabaseClient get _db => Supabase.instance.client;

  CrmPermissions get currentPermissions =>
      CrmPermissions.forRole(userProfile.value.roleType);

  ValueNotifier<CrmBundle?> bundleNotifier(String contractId) {
    return _bundles.putIfAbsent(
      contractId,
      () => ValueNotifier<CrmBundle?>(null),
    );
  }

  // --------------------------------------------------------------------------
  // 1. CONTRACTS LIST & AUTO-BRIDGE FROM EXISTING `advocate_client_links`
  // --------------------------------------------------------------------------

  Future<List<CrmContract>> fetchContracts() async {
    try {
      final rows = await _db
          .from('crm_contracts_summary')
          .select()
          .order('created_at', ascending: false);
      final list = rows
          .whereType<Map>()
          .map((m) => CrmContract.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      contracts.value = List<CrmContract>.unmodifiable(list);
      return list;
    } catch (e) {
      debugPrint('CrmRepository.fetchContracts warning: $e');
      return contracts.value;
    }
  }

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String? _validUuid(String? raw) {
    final s = (raw ?? '').trim();
    return _uuidRegex.hasMatch(s) ? s : null;
  }

  /// Finds an existing CRM contract for an `AdvocateClientLink` (or pair of IDs),
  /// and if the current user is an advocate, creates one automatically so the
  /// Case Folder opens seamlessly on first tap.
  Future<({CrmContract? contract, String? error})> ensureContractForLink({
    required String linkId,
    required String advocateId,
    required String clientId,
    required String clientName,
  }) async {
    try {
      final cleanAdvId = _validUuid(advocateId);
      final cleanClientId = _validUuid(clientId);

      // 1. Check by link_id first
      if (linkId.trim().isNotEmpty) {
        final byLink = await _db
            .from('crm_contracts_summary')
            .select()
            .eq('link_id', linkId.trim())
            .maybeSingle();
        if (byLink != null) {
          return (
            contract: CrmContract.fromJson(Map<String, dynamic>.from(byLink)),
            error: null,
          );
        }
      }

      // 2. Fallback check by (advocate_id, client_id)
      if (cleanAdvId != null && cleanClientId != null) {
        final byPair = await _db
            .from('crm_contracts_summary')
            .select()
            .eq('advocate_id', cleanAdvId)
            .eq('client_id', cleanClientId)
            .limit(1)
            .maybeSingle();
        if (byPair != null) {
          return (
            contract: CrmContract.fromJson(Map<String, dynamic>.from(byPair)),
            error: null,
          );
        }
      }

      // 2b. Shared team case fallback: if this advocate is an accepted team
      // member on a shared client's Case Folder, RLS already scopes this query
      // strictly to contracts the user has access to.
      if (cleanClientId != null) {
        final bySharedClient = await _db
            .from('crm_contracts_summary')
            .select()
            .eq('client_id', cleanClientId)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();
        if (bySharedClient != null) {
          return (
            contract: CrmContract.fromJson(
              Map<String, dynamic>.from(bySharedClient),
            ),
            error: null,
          );
        }
      }

      // 3. Auto-create only if current user has contract-creation rights (advocate)
      if (!currentPermissions.canEditContract) {
        return (contract: null, error: 'Advokat hali ish jildini ochmagan.');
      }

      final myUid = _db.auth.currentUser?.id;
      final inserted = await _db
          .from('crm_contracts')
          .insert(<String, dynamic>{
            'link_id': linkId.trim().isNotEmpty ? linkId.trim() : null,
            'advocate_id': myUid ?? cleanAdvId,
            'client_id': cleanClientId,
            'client_name': clientName,
            'status': 'Jarayonda',
            'start_date': DateTime.now().toIso8601String().split('T').first,
            'created_by': myUid,
          })
          .select()
          .single();

      final created = CrmContract.fromJson(Map<String, dynamic>.from(inserted));
      await fetchContracts();
      return (contract: created, error: null);
    } catch (e) {
      debugPrint('CrmRepository.ensureContractForLink error: $e');
      return (contract: null, error: 'Ish jildini ochishda xatolik: $e');
    }
  }

  // --------------------------------------------------------------------------
  // 2. FULL CASE FOLDER LOADER + REALTIME SYNC
  // --------------------------------------------------------------------------

  Future<void> loadContractBundle(String contractId) async {
    final notifier = bundleNotifier(contractId);
    if (notifier.value != null) {
      notifier.value = notifier.value!.copyWith(isLoading: true);
    }

    final perms = currentPermissions;
    try {
      final contractRow = await _db
          .from('crm_contracts_summary')
          .select()
          .eq('id', contractId)
          .maybeSingle();
      if (contractRow == null) return;
      final contract =
          CrmContract.fromJson(Map<String, dynamic>.from(contractRow));

      // Role-safe case table selection: clients MUST use crm_cases_client_view
      final casesTable =
          perms.canViewInternalCaseFields ? 'crm_cases' : 'crm_cases_client_view';
      final actionsTable = perms.canViewInternalCaseFields
          ? 'crm_case_actions'
          : 'crm_case_actions_client_view';

      final futures = await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
        _db
            .from(casesTable)
            .select()
            .eq('contract_id', contractId)
            .order('case_index', ascending: true),
        _db
            .from(actionsTable)
            .select()
            .eq('contract_id', contractId)
            .order('action_order', ascending: true)
            .order('created_at', ascending: true),
        _db
            .from('crm_hearings')
            .select()
            .eq('contract_id', contractId)
            .order('hearing_datetime', ascending: true),
        _db
            .from('crm_documents')
            .select()
            .eq('contract_id', contractId)
            .order('created_at', ascending: false),
        _db
            .from('crm_parties')
            .select()
            .eq('contract_id', contractId)
            .order('created_at', ascending: true),
        perms.canViewFinance
            ? _db
                .from('crm_transactions')
                .select()
                .eq('contract_id', contractId)
                .order('tx_date', ascending: false)
            : Future<List<dynamic>>.value(const <dynamic>[]),
        () async {
          try {
            return await _db
                .from('crm_additional_contracts')
                .select()
                .eq('contract_id', contractId)
                .order('contract_date', ascending: false)
                .order('created_at', ascending: false);
          } catch (_) {
            return const <dynamic>[];
          }
        }(),
      ]);

      final cases = futures[0]
          .whereType<Map>()
          .map((m) => CrmCase.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final caseActions = futures[1]
          .whereType<Map>()
          .map((m) => CrmCaseAction.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final hearings = futures[2]
          .whereType<Map>()
          .map((m) => CrmHearing.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final docs = futures[3]
          .whereType<Map>()
          .map((m) => CrmDocument.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final parties = futures[4]
          .whereType<Map>()
          .map((m) => CrmParty.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final txs = futures[5]
          .whereType<Map>()
          .map((m) => CrmTransaction.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final additionalContracts = futures[6]
          .whereType<Map>()
          .map((m) =>
              CrmAdditionalContract.fromJson(Map<String, dynamic>.from(m)))
          .toList();

      notifier.value = CrmBundle(
        contract: contract,
        additionalContracts:
            List<CrmAdditionalContract>.unmodifiable(additionalContracts),
        cases: List<CrmCase>.unmodifiable(cases),
        caseActions: List<CrmCaseAction>.unmodifiable(caseActions),
        hearings: List<CrmHearing>.unmodifiable(hearings),
        documents: List<CrmDocument>.unmodifiable(docs),
        parties: List<CrmParty>.unmodifiable(parties),
        transactions: List<CrmTransaction>.unmodifiable(txs),
        isLoading: false,
      );
    } catch (e) {
      debugPrint('CrmRepository.loadContractBundle error: $e');
      if (notifier.value != null) {
        notifier.value = notifier.value!.copyWith(isLoading: false);
      }
    }
  }

  void subscribeContract(String contractId) {
    if (_channels.containsKey(contractId)) return;
    final channel = _db.channel('crm_folder_$contractId');
    for (final table in const <String>[
      'crm_contracts',
      'crm_additional_contracts',
      'crm_cases',
      'crm_case_actions',
      'crm_hearings',
      'crm_documents',
      'crm_parties',
      'crm_transactions',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => loadContractBundle(contractId),
      );
    }
    channel.subscribe();
    _channels[contractId] = channel;
  }

  void unsubscribeContract(String contractId) {
    final ch = _channels.remove(contractId);
    if (ch != null) {
      _db.removeChannel(ch);
    }
  }

  // --------------------------------------------------------------------------
  // 3. CALENDAR HELPER (ALL UPCOMING HEARINGS FOR ADVOCATE CALENDAR)
  // --------------------------------------------------------------------------

  Future<List<CrmHearing>> fetchAllHearings() async {
    try {
      final rows = await _db
          .from('crm_hearings')
          .select()
          .order('hearing_datetime', ascending: true);
      final list = rows
          .whereType<Map>()
          .map((m) => CrmHearing.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      allUpcomingHearings.value = List<CrmHearing>.unmodifiable(list);
      return list;
    } catch (e) {
      debugPrint('CrmRepository.fetchAllHearings warning: $e');
      return allUpcomingHearings.value;
    }
  }

  // --------------------------------------------------------------------------
  // 4. CRUD METHODS FOR ALL 9 MODULES
  // --------------------------------------------------------------------------

  // Module 1: Contract update
  Future<String?> updateContract(CrmContract contract) async {
    try {
      await _db
          .from('crm_contracts')
          .update(contract.toWriteJson())
          .eq('id', contract.id);
      await loadContractBundle(contract.id);
      await fetchContracts();
      return null;
    } catch (e) {
      return 'Shartnomani saqlashda xatolik: $e';
    }
  }

  // Module 2: Case CRUD
  Future<String?> saveCase(CrmCase item, {bool isNew = false}) async {
    try {
      if (isNew || item.id.isEmpty) {
        final payload = item.toWriteJson();
        if ((payload['case_progress_key'] as String? ?? '').isEmpty) {
          payload['case_progress_key'] =
              'crm_${item.contractId}_case_${item.caseIndex}';
        }
        await _db.from('crm_cases').insert(payload);
      } else {
        await _db
            .from('crm_cases')
            .update(item.toWriteJson())
            .eq('id', item.id);
      }
      await loadContractBundle(item.contractId);
      return null;
    } catch (e) {
      return 'Ishni saqlashda xatolik: $e';
    }
  }

  Future<String?> deleteCase(String contractId, String caseId) async {
    try {
      await _db.from('crm_cases').delete().eq('id', caseId);
      await loadContractBundle(contractId);
      return null;
    } catch (e) {
      return "Ishni o'chirishda xatolik: $e";
    }
  }

  // Level 3: Case_Actions CRUD
  Future<String?> saveCaseAction(
    CrmCaseAction item, {
    bool isNew = false,
  }) async {
    try {
      final payload = item.toWriteJson();
      if (isNew || item.id.isEmpty) {
        payload['created_by'] = _db.auth.currentUser?.id;
        await _db.from('crm_case_actions').insert(payload);
      } else {
        await _db
            .from('crm_case_actions')
            .update(payload)
            .eq('id', item.id);
      }
      await loadContractBundle(item.contractId);
      return null;
    } catch (e) {
      return 'Harakatni saqlashda xatolik: $e';
    }
  }

  Future<String?> deleteCaseAction(String contractId, String actionId) async {
    try {
      await _db.from('crm_case_actions').delete().eq('id', actionId);
      await loadContractBundle(contractId);
      return null;
    } catch (e) {
      return "Harakatni o'chirishda xatolik: $e";
    }
  }

  // Module 1B: Additional Contracts CRUD
  Future<String?> saveAdditionalContract(
    CrmAdditionalContract item, {
    bool isNew = false,
  }) async {
    try {
      final payload = item.toWriteJson();
      final uid = _db.auth.currentUser?.id ?? '';
      if (isNew || item.id.isEmpty) {
        if (uid.isNotEmpty) payload['created_by'] = uid;
        await _db.from('crm_additional_contracts').insert(payload);
      } else {
        await _db
            .from('crm_additional_contracts')
            .update(payload)
            .eq('id', item.id);
      }
      await loadContractBundle(item.contractId);
      return null;
    } catch (e) {
      return "Qo'shimcha shartnomani saqlashda xatolik: $e";
    }
  }

  Future<String?> deleteAdditionalContract(
    String contractId,
    String additionalContractId,
  ) async {
    try {
      await _db
          .from('crm_additional_contracts')
          .delete()
          .eq('id', additionalContractId);
      await loadContractBundle(contractId);
      return null;
    } catch (e) {
      return "Qo'shimcha shartnomani o'chirishda xatolik: $e";
    }
  }

  // Module 3: Hearing CRUD
  Future<String?> saveHearing(CrmHearing item, {bool isNew = false}) async {
    try {
      if (isNew || item.id.isEmpty) {
        await _db.from('crm_hearings').insert(item.toWriteJson());
      } else {
        await _db
            .from('crm_hearings')
            .update(item.toWriteJson())
            .eq('id', item.id);
      }
      await loadContractBundle(item.contractId);
      await fetchAllHearings();
      return null;
    } catch (e) {
      return 'Majlis sanasini saqlashda xatolik: $e';
    }
  }

  Future<String?> deleteHearing(String contractId, String hearingId) async {
    try {
      await _db.from('crm_hearings').delete().eq('id', hearingId);
      await loadContractBundle(contractId);
      await fetchAllHearings();
      return null;
    } catch (e) {
      return "Majlisni o'chirishda xatolik: $e";
    }
  }

  // Modules 4, 5, 7: Document CRUD (+ Client Module 5 Upload & Staff Confirmation)
  Future<String?> saveDocument(CrmDocument doc, {bool isNew = false}) async {
    try {
      final uid = _db.auth.currentUser?.id;
      final payload = doc.toWriteJson();
      if (isNew || doc.id.isEmpty) {
        payload['uploaded_by'] = uid;
        if (currentPermissions.isClient) {
          payload['doc_category'] = 'submitted';
          payload['submitted_by_client'] = true;
          payload['staff_confirmed'] = false;
        }
        await _db.from('crm_documents').insert(payload);
      } else {
        await _db.from('crm_documents').update(payload).eq('id', doc.id);
      }
      await loadContractBundle(doc.contractId);
      return null;
    } catch (e) {
      return 'Hujjatni saqlashda xatolik: $e';
    }
  }

  Future<String?> confirmClientDocument(String contractId, String docId) async {
    try {
      await _db
          .from('crm_documents')
          .update(<String, dynamic>{'staff_confirmed': true})
          .eq('id', docId);
      await loadContractBundle(contractId);
      return null;
    } catch (e) {
      return 'Hujjatni tasdiqlashda xatolik: $e';
    }
  }

  Future<String?> deleteDocument(CrmDocument doc) async {
    try {
      await _db.from('crm_documents').delete().eq('id', doc.id);
      if (doc.filePath.isNotEmpty) {
        try {
          await _db.storage.from(storageBucket).remove(<String>[doc.filePath]);
        } catch (_) {}
      }
      await loadContractBundle(doc.contractId);
      return null;
    } catch (e) {
      return "Hujjatni o'chirishda xatolik: $e";
    }
  }

  // Module 6: Party (Rekvizitlar) CRUD
  Future<String?> saveParty(CrmParty party, {bool isNew = false}) async {
    try {
      final payload = party.toWriteJson();
      if (currentPermissions.isClient) {
        payload['user_id'] = _db.auth.currentUser?.id;
        payload['party_status'] = 'Ishonch bildiruvchi';
      }
      if (isNew || party.id.isEmpty) {
        await _db.from('crm_parties').insert(payload);
      } else {
        await _db.from('crm_parties').update(payload).eq('id', party.id);
      }
      await loadContractBundle(party.contractId);
      return null;
    } catch (e) {
      return 'Rekvizitni saqlashda xatolik: $e';
    }
  }

  Future<String?> deleteParty(String contractId, String partyId) async {
    try {
      await _db.from('crm_parties').delete().eq('id', partyId);
      await loadContractBundle(contractId);
      return null;
    } catch (e) {
      return "Rekvizitni o'chirishda xatolik: $e";
    }
  }

  // Modules 8 & 9: Transactions (Kirim / Chiqim) CRUD
  Future<String?> saveTransaction(
    CrmTransaction tx, {
    bool isNew = false,
  }) async {
    try {
      final payload = tx.toWriteJson();
      if (isNew || tx.id.isEmpty) {
        payload['created_by'] = _db.auth.currentUser?.id;
        await _db.from('crm_transactions').insert(payload);
      } else {
        await _db.from('crm_transactions').update(payload).eq('id', tx.id);
      }
      await loadContractBundle(tx.contractId);
      await fetchContracts();
      return null;
    } catch (e) {
      return "To'lov/xarajatni saqlashda xatolik: $e";
    }
  }

  Future<String?> deleteTransaction(CrmTransaction tx) async {
    try {
      await _db.from('crm_transactions').delete().eq('id', tx.id);
      if (tx.receiptFilePath.isNotEmpty) {
        try {
          await _db.storage
              .from(storageBucket)
              .remove(<String>[tx.receiptFilePath]);
        } catch (_) {}
      }
      await loadContractBundle(tx.contractId);
      await fetchContracts();
      return null;
    } catch (e) {
      return "Yozuvni o'chirishda xatolik: $e";
    }
  }

  // --------------------------------------------------------------------------
  // 5. FILE STORAGE: UPLOAD, PREVIEW (OPEN) & SHARE
  // Path convention: {contractId}/{category}/{timestamp}_{safeName}
  // categories: order | prepared | submitted | incoming | receipts
  // --------------------------------------------------------------------------

  Future<({String path, String fileName, int size})?> uploadFile({
    required String contractId,
    required String category,
    required String fileName,
    Uint8List? bytes,
    File? file,
  }) async {
    Uint8List? data = bytes;
    if ((data == null || data.isEmpty) && file != null) {
      try {
        data = await file.readAsBytes();
      } catch (_) {}
    }
    if (data == null || data.isEmpty) return null;

    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath =
        '$contractId/$category/${DateTime.now().millisecondsSinceEpoch}_$safeName';

    await _db.storage.from(storageBucket).uploadBinary(
          storagePath,
          data,
          fileOptions: const FileOptions(upsert: true),
        );

    return (path: storagePath, fileName: fileName, size: data.length);
  }

  Future<File?> downloadToTemp({
    required String storagePath,
    required String fileName,
  }) async {
    if (storagePath.isEmpty) return null;
    final bytes = await _db.storage.from(storageBucket).download(storagePath);
    if (bytes.isEmpty) return null;
    final dir = await getTemporaryDirectory();
    final safeName = fileName.isNotEmpty
        ? fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')
        : storagePath.split('/').last;
    final outFile = File('${dir.path}${Platform.pathSeparator}$safeName');
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile;
  }

  Future<String?> openFile({
    required String storagePath,
    required String fileName,
  }) async {
    try {
      final f = await downloadToTemp(
        storagePath: storagePath,
        fileName: fileName,
      );
      if (f == null) return 'Fayl topilmadi.';
      final res = await OpenFilex.open(f.path);
      if (res.type != ResultType.done) {
        return 'Faylni ochish uchun mos ilova topilmadi.';
      }
      return null;
    } catch (e) {
      return 'Faylni yuklashda xatolik: $e';
    }
  }

  Future<String?> shareFile({
    required String storagePath,
    required String fileName,
  }) async {
    try {
      final f = await downloadToTemp(
        storagePath: storagePath,
        fileName: fileName,
      );
      if (f == null) return 'Fayl topilmadi.';
      await Share.shareXFiles(<XFile>[XFile(f.path)], text: fileName);
      return null;
    } catch (e) {
      return 'Faylni ulashishda xatolik: $e';
    }
  }
}
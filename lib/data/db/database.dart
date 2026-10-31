import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/interest_rate.dart';
import '../models/card_movement.dart';
import '../models/card_statement.dart';
import '../models/installment_purchase.dart';
import '../models/commercial_quota.dart';
import '../models/credit.dart';
import '../models/installment.dart';
import '../models/loan_abono.dart';
import '../models/pago_realizado.dart';
import '../models/finance_models.dart';
import '../../domain/finance_ledger.dart';
import 'connection.dart';
import 'tables.dart';
import 'tables_finance.dart';

part 'database.g.dart';

/// Thrown by [AppDatabase.deleteCommercialQuota] when [activeCount]
/// purchases still reference the quota and aren't fully paid off — the UI
/// surfaces this as a specific, accurate message instead of a raw
/// exception or a generic "still has purchases" that's wrong once every
/// purchase has actually been paid.
class QuotaHasActivePurchasesException implements Exception {
  final int activeCount;
  const QuotaHasActivePurchasesException(this.activeCount);
  @override
  String toString() =>
      'QuotaHasActivePurchasesException: $activeCount active purchase(s)';
}

/// Thrown by [AppDatabase.deleteFinanceAccountSafely] when [count]
/// transactions still reference the account (as origin or transfer
/// destination) — the UI should offer archiving or a confirmed hard delete
/// instead of silently losing history.
class AccountHasTransactionsException implements Exception {
  final int count;
  const AccountHasTransactionsException(this.count);
  @override
  String toString() =>
      'AccountHasTransactionsException: $count transacción(es) asociada(s)';
}

/// App-wide Drift database. Replaces app.js's single Dexie `kv` table (which
/// just stashed the whole `state` object as one JSON blob) with a proper
/// relational schema — see lib/data/db/tables.dart for the mapping notes.
@DriftDatabase(tables: [
  Credits, Installments, CardMovements, CardStatements,
  InstallmentPurchases, LoanAbonos, CommercialQuotas, PagosRealizados,
  FinanceAccounts, FinanceCategories, FinanceTransactions, FinanceBudgets,
  FinancePlaces, FinanceTemplates, FinanceReservations, FinanceGoalMovements,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(openConnection());

  /// For tests: pass an in-memory executor directly.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 25;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        onUpgrade: (m, from, to) async {
          // Algunos dispositivos (incl. el de desarrollo) ya tienen estas
          // columnas/tablas de iteraciones previas de hot-restart aunque su
          // PRAGMA user_version no haya llegado a esa versión todavía.
          // Verificar con PRAGMA table_info / sqlite_master antes de cada
          // ADD COLUMN / CREATE TABLE evita "duplicate column name"/"table
          // exists".
          Future<Set<String>> colsOf(String table) async {
            final rows = await customSelect('PRAGMA table_info($table)').get();
            return rows.map((r) => r.read<String>('name')).toSet();
          }

          Future<bool> tableExists(String table) async {
            final rows = await customSelect(
                    "SELECT name FROM sqlite_master WHERE type='table' AND name='$table'")
                .get();
            return rows.isNotEmpty;
          }

          if (from < 2) {
            await m.addColumn(credits, credits.interestRateType);
          }
          if (from < 3) {
            await m.createTable(loanAbonos);
          }
          if (from < 4) {
            await m.addColumn(credits, credits.scheduleManuallyAdjusted);
          }
          if (from < 5) {
            await m.addColumn(loanAbonos, loanAbonos.previousQuotaAmount);
            await m.addColumn(
                loanAbonos, loanAbonos.previousInstallmentsSnapshot);
          }
          if (from < 6) {
            await m.createTable(commercialQuotas);
            await m.addColumn(credits, credits.quotaId);
            await m.addColumn(credits, credits.interestUnknown);
            await m.addColumn(credits, credits.earlyPaymentWaivesInterest);
          }
          if (from < 7) {
            await m.addColumn(commercialQuotas, commercialQuotas.voucherPattern);
          }
          if (from < 8) {
            await m.addColumn(commercialQuotas, commercialQuotas.entityType);
            await m.addColumn(commercialQuotas, commercialQuotas.cutoffDay);
            await m.addColumn(
                commercialQuotas, commercialQuotas.paymentOffsetDays);
            await m.addColumn(commercialQuotas, commercialQuotas.managementFee);
            await m.addColumn(
                commercialQuotas, commercialQuotas.managementFeeFrequency);
          }
          if (from < 9) {
            await m.addColumn(credits, credits.cardDesign);
          }
          if (from < 10) {
            await m.addColumn(credits, credits.paymentDueDay);
            await m.addColumn(credits, credits.oneInstallmentInterestPolicy);
            // Poblar paymentDueDay para tarjetas existentes.
            // Si no hay filas card, el UPDATE no falla (afecta 0 filas).
            await customStatement('''
              UPDATE credits
              SET payment_due_day = ((cutoff_day + payment_due_offset_days - 1) % 31) + 1
              WHERE type = 'card'
                AND cutoff_day IS NOT NULL
                AND payment_due_offset_days IS NOT NULL
            ''');
          }
          if (from < 11) {
            await m.addColumn(cardMovements, cardMovements.advanceInstallments);
            await m.addColumn(cardMovements, cardMovements.advanceInterestRate);
            await m.addColumn(cardMovements, cardMovements.advanceInterestRateType);
            await m.addColumn(cardMovements, cardMovements.advanceCommission);
            await m.addColumn(cardMovements, cardMovements.advanceFirstPaymentDate);
            await m.addColumn(cardMovements, cardMovements.advanceDestination);
          }
          if (from < 13) {
            await m.createTable(financeAccounts);
            await m.createTable(financeCategories);
            await m.createTable(financeTransactions);
            await m.createTable(financeBudgets);
          }
          if (from < 14) {
            if (from == 13) {
              // Para dispositivos en v12, las tablas Finance ya se crean con
              // el schema completo en el bloque if(from<13) de arriba, por lo
              // que addColumn solo aplica para upgrades v13→v14.
              await m.addColumn(financeAccounts, financeAccounts.esFavorito);
              await m.addColumn(financeCategories, financeCategories.parentId);
              await m.addColumn(financeTransactions, financeTransactions.personaSitio);
              await m.addColumn(financeTransactions, financeTransactions.hora);
              await m.addColumn(financeTransactions, financeTransactions.transferToAccountId);
            }
            await m.createTable(financePlaces);
            await m.createTable(financeTemplates);
          }
          if (from < 12) {
            // notification_days_before may already exist on devices that ran
            // the CosasNuevas branch (where it was added at v11 before the
            // schema version was bumped). Guard with PRAGMA table_info to
            // avoid "duplicate column name" on those devices.
            final creditCols =
                await customSelect('PRAGMA table_info(credits)').get();
            final creditColNames =
                creditCols.map((r) => r.read<String>('name')).toSet();
            if (!creditColNames.contains('notification_days_before')) {
              await m.addColumn(credits, credits.notificationDaysBefore);
            }

            final movCols =
                await customSelect('PRAGMA table_info(card_movements)').get();
            final movColNames =
                movCols.map((r) => r.read<String>('name')).toSet();
            if (!movColNames.contains('categoria')) {
              await m.addColumn(cardMovements, cardMovements.categoria);
            }

            // pagosRealizados table may not exist yet — only create if absent.
            final tables =
                await customSelect("SELECT name FROM sqlite_master WHERE type='table' AND name='pagos_realizados'").get();
            if (tables.isEmpty) {
              await m.createTable(pagosRealizados);
            }
          }
          if (from < 17) {
            // v15/v16/v17 se desarrollaron en vivo esta sesión: algunos
            // dispositivos (incl. el de desarrollo) ya tienen estas
            // columnas/tablas de iteraciones previas de hot-restart aunque
            // su PRAGMA user_version no haya llegado a esa versión todavía.
            // Igual que el guard de from<12 para notification_days_before:
            // verificar con PRAGMA table_info antes de cada ADD COLUMN /
            // CREATE TABLE evita "duplicate column name"/"table exists".
            if (from < 15) {
              if (!await tableExists('card_statements')) {
                await m.createTable(cardStatements);
              }
              final movCols = await colsOf('card_movements');
              if (!movCols.contains('installment_index')) {
                await m.addColumn(cardMovements, cardMovements.installmentIndex);
              }
              if (!movCols.contains('statement_cutoff')) {
                await m.addColumn(cardMovements, cardMovements.statementCutoff);
              }
            }
            if (from < 16) {
              if (!await tableExists('installment_purchases')) {
                await m.createTable(installmentPurchases);
              }
              final movCols = await colsOf('card_movements');
              if (!movCols.contains('statement_id')) {
                await m.addColumn(cardMovements, cardMovements.statementId);
              }
              if (!movCols.contains('installment_purchase_id')) {
                await m.addColumn(
                    cardMovements, cardMovements.installmentPurchaseId);
              }
            }
            if (from >= 15 && from < 17) {
              final stmtCols = await colsOf('card_statements');
              if (!stmtCols.contains('opening_balance')) {
                await m.addColumn(cardStatements, cardStatements.openingBalance);
              }
            }
          }
          if (from < 18) {
            final acctCols = await customSelect('PRAGMA table_info(finance_accounts)').get();
            if (!acctCols.map((r) => r.read<String>('name')).contains('descripcion')) {
              await m.addColumn(financeAccounts, financeAccounts.descripcion);
            }
          }
          if (from < 19) {
            if (!await tableExists('finance_reservations')) {
              await m.createTable(financeReservations);
            }
            final txCols = await colsOf('finance_transactions');
            if (!txCols.contains('revision_nota')) {
              await m.addColumn(financeTransactions, financeTransactions.revisionNota);
            }
          }
          if (from < 20) {
            final resCols = await colsOf('finance_reservations');
            if (!resCols.contains('monto_objetivo')) {
              await m.addColumn(financeReservations, financeReservations.montoObjetivo);
            }
            if (!resCols.contains('fecha_limite')) {
              await m.addColumn(financeReservations, financeReservations.fechaLimite);
            }
            if (!resCols.contains('estado')) {
              await m.addColumn(financeReservations, financeReservations.estado);
            }
          }
          if (from < 21) {
            if (!await tableExists('finance_goal_movements')) {
              await m.createTable(financeGoalMovements);
            }
            final resCols = await colsOf('finance_reservations');
            if (!resCols.contains('modalidad')) {
              await m.addColumn(financeReservations, financeReservations.modalidad);
            }
            // accountId pasa a nullable: SQLite no soporta ALTER COLUMN
            // para quitar NOT NULL, así que se reconstruye la tabla
            // (crear nueva con el schema correcto, copiar datos, borrar
            // vieja, renombrar) — patrón estándar de migración SQLite.
            // Se detecta si ya quedó nullable (dispositivos que ya
            // pasaron por esto) leyendo PRAGMA table_info: notnull == 0
            // en la fila de account_id.
            final infoRows =
                await customSelect('PRAGMA table_info(finance_reservations)')
                    .get();
            final accountIdRow = infoRows
                .firstWhere((r) => r.read<String>('name') == 'account_id');
            final accountIdEsNullable = accountIdRow.read<int>('notnull') == 0;
            if (!accountIdEsNullable) {
              await customStatement('''
                CREATE TABLE finance_reservations_new (
                  id TEXT NOT NULL PRIMARY KEY,
                  account_id TEXT NULL REFERENCES finance_accounts(id),
                  nombre TEXT NOT NULL,
                  monto REAL NOT NULL,
                  creada_en TEXT NOT NULL,
                  monto_objetivo REAL NOT NULL DEFAULT 0,
                  fecha_limite TEXT NULL,
                  estado TEXT NOT NULL DEFAULT 'activa',
                  modalidad TEXT NOT NULL DEFAULT 'vinculada'
                )
              ''');
              await customStatement('''
                INSERT INTO finance_reservations_new
                SELECT id, account_id, nombre, monto, creada_en,
                       monto_objetivo, fecha_limite, estado, modalidad
                FROM finance_reservations
              ''');
              await customStatement('DROP TABLE finance_reservations');
              await customStatement(
                  'ALTER TABLE finance_reservations_new RENAME TO finance_reservations');
            }
          }
          if (from < 22) {
            final txCols = await colsOf('finance_transactions');
            if (!txCols.contains('carga_presupuesto_category_id')) {
              await m.addColumn(
                  financeTransactions, financeTransactions.cargaPresupuestoCategoryId);
            }
          }
          if (from < 23) {
            final budgetCols = await colsOf('finance_budgets');
            if (!budgetCols.contains('auto_repetir')) {
              await m.addColumn(financeBudgets, financeBudgets.autoRepetir);
            }
          }
          if (from < 24) {
            // Ninguna tabla tenía índices hasta ahora — toda consulta
            // filtrada por credit_id/account_id/fecha hacía table scan
            // completo. CREATE INDEX IF NOT EXISTS es idempotente, así
            // que es seguro repetir esta migración si acaso.
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_installments_credit_id ON installments(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_card_movements_credit_id ON card_movements(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_installment_purchases_credit_id ON installment_purchases(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_card_statements_credit_id ON card_statements(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_pagos_realizados_credit_id ON pagos_realizados(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_loan_abonos_credit_id ON loan_abonos(credit_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_finance_tx_account ON finance_transactions(account_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_finance_tx_transfer_to ON finance_transactions(transfer_to_account_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_finance_tx_fecha ON finance_transactions(fecha)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_finance_reservations_account ON finance_reservations(account_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_finance_goal_movements_goal ON finance_goal_movements(goal_id)');
            // Único por ser también la clave de negocio real del
            // presupuesto (ver upsertFinanceBudget) — envuelto en
            // try/catch porque una base con datos duplicados preexistentes
            // (que no deberían existir, dado que upsertFinanceBudget
            // siempre busca antes de insertar) no debe romper el resto de
            // esta migración ni dejar la app sin abrir.
            try {
              await customStatement(
                  'CREATE UNIQUE INDEX IF NOT EXISTS idx_finance_budgets_key ON finance_budgets(category_id, anio, mes)');
            } catch (_) {
              await customStatement(
                  'CREATE INDEX IF NOT EXISTS idx_finance_budgets_key ON finance_budgets(category_id, anio, mes)');
            }
          }
          if (from < 25) {
            final txCols = await colsOf('finance_transactions');
            if (!txCols.contains('goal_id')) {
              await m.addColumn(financeTransactions, financeTransactions.goalId);
            }
          }
        },
        // SQLite ignores FK constraints (like Credits.quotaId's
        // onDelete: restrict) unless this pragma is set per-connection —
        // it does not persist in the schema itself.
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  // --- Domain <-> row mapping -------------------------------------------

  LoanCredit _loanFromRow(
      CreditRow row, List<Installment> installments, List<LoanAbono> abonos) {
    return LoanCredit(
      id: row.id,
      name: row.name,
      lender: row.lender,
      color: row.color,
      notes: row.notes,
      location: row.location,
      card: row.card,
      totalAmount: row.totalAmount ?? 0,
      quotaAmount: row.quotaAmount ?? 0,
      totalInstallments: row.totalInstallments ?? 0,
      frequency: row.frequency ?? CreditFrequency.monthly,
      startDate: row.startDate ?? '',
      interestRate: row.interestRate ?? 0,
      interestRateType:
          row.interestRateType ?? InterestRateType.effectiveAnnual,
      installments: installments,
      abonos: abonos,
      scheduleManuallyAdjusted: row.scheduleManuallyAdjusted,
      quotaId: row.quotaId,
      interestUnknown: row.interestUnknown,
      earlyPaymentWaivesInterest: row.earlyPaymentWaivesInterest,
      cardDesign: row.cardDesign,
      notificationDaysBefore: row.notificationDaysBefore,
    );
  }

  CardCredit _cardFromRow(
      CreditRow row, List<CardMovement> movements,
      List<CardStatement> statements,
      List<InstallmentPurchase> installmentPurchases) {
    return CardCredit(
      id: row.id,
      name: row.name,
      lender: row.lender,
      color: row.color,
      notes: row.notes,
      creditLimit: row.creditLimit ?? 0,
      currentBalance: row.currentBalance ?? 0,
      cutoffDay: row.cutoffDay ?? 1,
      paymentDueOffsetDays: row.paymentDueOffsetDays ?? 20,
      interestRate: row.interestRate ?? 0,
      interestRateType:
          row.interestRateType ?? InterestRateType.effectiveAnnual,
      managementFee: row.managementFee ?? 0,
      managementFeeFrequency:
          row.managementFeeFrequency ?? ManagementFeeFrequency.monthly,
      cycleCount: row.cycleCount ?? 0,
      lastAccrualCutoff: row.lastAccrualCutoff,
      quotaId: row.quotaId,
      cardDesign: row.cardDesign,
      paymentDueDay: row.paymentDueDay,
      oneInstallmentInterestPolicy: row.oneInstallmentInterestPolicy,
      notificationDaysBefore: row.notificationDaysBefore,
      movements: movements,
      statements: statements,
      installmentPurchases: installmentPurchases,
    );
  }

  CreditsCompanion _creditToCompanion(Credit credit) {
    if (credit is LoanCredit) {
      return CreditsCompanion.insert(
        id: credit.id,
        type: CreditType.loan,
        name: credit.name,
        lender: credit.lender,
        color: Value(credit.color),
        notes: Value(credit.notes),
        location: Value(credit.location),
        card: Value(credit.card),
        totalAmount: Value(credit.totalAmount),
        quotaAmount: Value(credit.quotaAmount),
        totalInstallments: Value(credit.totalInstallments),
        frequency: Value(credit.frequency),
        startDate: Value(credit.startDate),
        interestRate: Value(credit.interestRate),
        interestRateType: Value(credit.interestRateType),
        scheduleManuallyAdjusted: Value(credit.scheduleManuallyAdjusted),
        quotaId: Value(credit.quotaId),
        interestUnknown: Value(credit.interestUnknown),
        earlyPaymentWaivesInterest: Value(credit.earlyPaymentWaivesInterest),
        cardDesign: Value(credit.cardDesign),
        notificationDaysBefore: Value(credit.notificationDaysBefore),
      );
    } else if (credit is CardCredit) {
      return CreditsCompanion.insert(
        id: credit.id,
        type: CreditType.card,
        name: credit.name,
        lender: credit.lender,
        color: Value(credit.color),
        notes: Value(credit.notes),
        interestRate: Value(credit.interestRate),
        interestRateType: Value(credit.interestRateType),
        creditLimit: Value(credit.creditLimit),
        currentBalance: Value(credit.currentBalance),
        cutoffDay: Value(credit.cutoffDay),
        paymentDueOffsetDays: Value(credit.paymentDueOffsetDays),
        managementFee: Value(credit.managementFee),
        managementFeeFrequency: Value(credit.managementFeeFrequency),
        cycleCount: Value(credit.cycleCount),
        lastAccrualCutoff: Value(credit.lastAccrualCutoff),
        quotaId: Value(credit.quotaId),
        cardDesign: Value(credit.cardDesign),
        paymentDueDay: Value(credit.paymentDueDay),
        oneInstallmentInterestPolicy:
            Value(credit.oneInstallmentInterestPolicy),
        notificationDaysBefore: Value(credit.notificationDaysBefore),
      );
    }
    throw ArgumentError('Unknown credit subtype: ${credit.runtimeType}');
  }

  // --- Public API ----------------------------------------------------------

  /// Loads the full list of credits (with their installments/movements),
  /// equivalent to app.js's `state.credits` after loadState().
  Future<List<Credit>> loadAllCredits() async {
    final rows = await select(credits).get();
    final allCreditIds = rows.map((r) => r.id).toList();

    // Batched per-table queries instead of 2-3 queries PER credit. `.isIn([])`
    // returns an empty result set in Drift (not "everything"), so the
    // empty-credits edge case naturally yields empty maps below.
    final movementRows = await (select(cardMovements)
          ..where((m) => m.creditId.isIn(allCreditIds))
          ..orderBy([(m) => OrderingTerm.asc(m.rowId)]))
        .get();
    final statementRows = await (select(cardStatements)
          ..where((s) => s.creditId.isIn(allCreditIds))
          ..orderBy([(s) => OrderingTerm.asc(s.cutoffDate)]))
        .get();
    final installmentPurchaseRows = await (select(installmentPurchases)
          ..where((p) => p.creditId.isIn(allCreditIds))
          ..orderBy([(p) => OrderingTerm.asc(p.purchaseDate)]))
        .get();
    final instRowsAll = await (select(installments)
          ..where((i) => i.creditId.isIn(allCreditIds))
          ..orderBy([(i) => OrderingTerm.asc(i.number)]))
        .get();
    final abonoRowsAll = await (select(loanAbonos)
          ..where((a) => a.creditId.isIn(allCreditIds))
          ..orderBy([(a) => OrderingTerm.asc(a.rowId)]))
        .get();

    final movementsByCredit = <String, List<CardMovementRow>>{};
    for (final m in movementRows) {
      (movementsByCredit[m.creditId] ??= []).add(m);
    }
    final statementsByCredit = <String, List<CardStatementRow>>{};
    for (final s in statementRows) {
      (statementsByCredit[s.creditId] ??= []).add(s);
    }
    final installmentPurchasesByCredit =
        <String, List<InstallmentPurchaseRow>>{};
    for (final p in installmentPurchaseRows) {
      (installmentPurchasesByCredit[p.creditId] ??= []).add(p);
    }
    final installmentsByCredit = <String, List<InstallmentRow>>{};
    for (final i in instRowsAll) {
      (installmentsByCredit[i.creditId] ??= []).add(i);
    }
    final abonosByCredit = <String, List<LoanAbonoRow>>{};
    for (final a in abonoRowsAll) {
      (abonosByCredit[a.creditId] ??= []).add(a);
    }

    final result = <Credit>[];
    for (final row in rows) {
      if (row.type == CreditType.card) {
        final movementRows = movementsByCredit[row.id] ?? const [];
        final statementRows = statementsByCredit[row.id] ?? const [];
        final installmentPurchaseRows =
            installmentPurchasesByCredit[row.id] ?? const [];
        result.add(_cardFromRow(
          row,
          movementRows
              .map((m) => CardMovement(
                    date: m.date,
                    type: m.type,
                    amount: m.amount,
                    note: m.note,
                    advanceInstallments: m.advanceInstallments,
                    advanceInterestRate: m.advanceInterestRate,
                    advanceInterestRateType: m.advanceInterestRateType,
                    advanceCommission: m.advanceCommission,
                    advanceFirstPaymentDate: m.advanceFirstPaymentDate,
                    advanceDestination: m.advanceDestination,
                    categoria: m.categoria,
                    installmentIndex: m.installmentIndex,
                    statementCutoff: m.statementCutoff,
                    statementId: m.statementId,
                    installmentPurchaseId: m.installmentPurchaseId,
                  ))
              .toList(),
          statementRows
              .map((s) => CardStatement(
                    id: s.id,
                    creditId: s.creditId,
                    cutoffDate: s.cutoffDate,
                    dueDate: s.dueDate,
                    closingBalance: s.closingBalance,
                    openingBalance: s.openingBalance,
                    paidAmount: s.paidAmount,
                    status: s.status,
                    createdAt: s.createdAt,
                  ))
              .toList(),
          installmentPurchaseRows
              .map((p) => InstallmentPurchase(
                    id: p.id,
                    creditId: p.creditId,
                    purchaseDate: p.purchaseDate,
                    totalAmount: p.totalAmount,
                    installments: p.installments,
                    perInstallmentAmount: p.perInstallmentAmount,
                    lastInstallmentAmount: p.lastInstallmentAmount,
                    note: p.note,
                    categoria: p.categoria,
                    installmentsBilled: p.installmentsBilled,
                    createdAt: p.createdAt,
                  ))
              .toList(),
        ));
      } else {
        final instRows = installmentsByCredit[row.id] ?? const [];
        final abonoRows = abonosByCredit[row.id] ?? const [];
        result.add(_loanFromRow(
          row,
          instRows
              .map((i) => Installment(
                    number: i.number,
                    dueDate: i.dueDate,
                    amount: i.amount,
                    principal: i.principal,
                    interest: i.interest,
                    paid: i.paid,
                    paymentDate: i.paymentDate,
                    interestWaived: i.interestWaived,
                  ))
              .toList(),
          abonoRows
              .map((a) => LoanAbono(
                    date: a.date,
                    amount: a.amount,
                    note: a.note,
                    installmentsSkipped: a.installmentsSkipped,
                    previousQuotaAmount: a.previousQuotaAmount,
                    previousInstallmentsSnapshot:
                        a.previousInstallmentsSnapshot == null
                            ? null
                            : (jsonDecode(a.previousInstallmentsSnapshot!)
                                    as List<dynamic>)
                                .map((e) => Installment.fromJson(
                                    e as Map<String, dynamic>))
                                .toList(),
                  ))
              .toList(),
        ));
      }
    }
    return result;
  }

  /// Inserts or fully replaces [credit] and its children (installments or
  /// movements), matching app.js's pattern of always writing the whole
  /// credit object back on save.
  Future<List<CommercialQuota>> loadAllCommercialQuotas() async {
    final rows = await select(commercialQuotas).get();
    return rows
        .map((r) => CommercialQuota(
              id: r.id,
              brand: r.brand,
              limit: r.limit,
              notes: r.notes,
              voucherPattern: r.voucherPattern,
              entityType: r.entityType,
              cutoffDay: r.cutoffDay,
              paymentOffsetDays: r.paymentOffsetDays,
              managementFee: r.managementFee,
              managementFeeFrequency: r.managementFeeFrequency,
            ))
        .toList();
  }

  Future<void> upsertCommercialQuota(CommercialQuota quota) async {
    await into(commercialQuotas).insertOnConflictUpdate(
      CommercialQuotasCompanion.insert(
        id: quota.id,
        brand: quota.brand,
        limit: quota.limit,
        notes: Value(quota.notes),
        voucherPattern: Value(quota.voucherPattern),
        entityType: Value(quota.entityType),
        cutoffDay: Value(quota.cutoffDay),
        paymentOffsetDays: Value(quota.paymentOffsetDays),
        managementFee: Value(quota.managementFee),
        managementFeeFrequency: Value(quota.managementFeeFrequency),
      ),
    );
  }

  /// Throws a Drift/SQLite foreign-key-violation exception if any Credits
  /// row still references this quota (onDelete: restrict on Credits.quotaId
  /// — see tables.dart). Callers must catch and show a clear message
  /// instead of letting the raw exception reach the user.
  /// A purchase counts as "active" (blocks deletion) unless it has at
  /// least one installment and every one of them is paid — a purchase
  /// with zero installments is never treated as safely paid off.
  Future<bool> _isPurchaseFullyPaid(String creditId) async {
    final rows = await (select(installments)
          ..where((i) => i.creditId.equals(creditId)))
        .get();
    if (rows.isEmpty) return false;
    return rows.every((i) => i.paid);
  }

  /// Deletes [id] if none of its referencing purchases are still active.
  /// Purchases that are fully paid off are unlinked (their `quotaId` set to
  /// null) instead of blocking the delete, so paying off every purchase in
  /// a cupo never traps the user with an undeletable, permanently "active"
  /// quota — but their payment history is kept, just no longer grouped.
  /// Throws [QuotaHasActivePurchasesException] if any purchase is still
  /// active.
  Future<void> deleteCommercialQuota(String id) async {
    await transaction(() async {
      final purchases = await (select(credits)
            ..where((c) => c.quotaId.equals(id)))
          .get();

      var activeCount = 0;
      final paidIds = <String>[];
      for (final row in purchases) {
        if (await _isPurchaseFullyPaid(row.id)) {
          paidIds.add(row.id);
        } else {
          activeCount++;
        }
      }

      if (activeCount > 0) {
        throw QuotaHasActivePurchasesException(activeCount);
      }

      for (final purchaseId in paidIds) {
        await (update(credits)..where((c) => c.id.equals(purchaseId)))
            .write(const CreditsCompanion(quotaId: Value(null)));
      }
      await (delete(commercialQuotas)..where((q) => q.id.equals(id))).go();
    });
  }

  Future<void> upsertCredit(Credit credit) async {
    await transaction(() async {
      await into(credits).insertOnConflictUpdate(_creditToCompanion(credit));

      if (credit is LoanCredit) {
        await (delete(installments)..where((i) => i.creditId.equals(credit.id)))
            .go();
        for (final inst in credit.installments) {
          await into(installments).insert(InstallmentsCompanion.insert(
            creditId: credit.id,
            number: inst.number,
            dueDate: inst.dueDate,
            amount: inst.amount,
            principal: inst.principal,
            interest: inst.interest,
            paid: Value(inst.paid),
            paymentDate: Value(inst.paymentDate),
            interestWaived: Value(inst.interestWaived),
          ));
        }
        await (delete(loanAbonos)..where((a) => a.creditId.equals(credit.id)))
            .go();
        for (final abono in credit.abonos) {
          await into(loanAbonos).insert(LoanAbonosCompanion.insert(
            creditId: credit.id,
            date: abono.date,
            amount: abono.amount,
            note: Value(abono.note),
            installmentsSkipped: Value(abono.installmentsSkipped),
            previousQuotaAmount: Value(abono.previousQuotaAmount),
            previousInstallmentsSnapshot: Value(
              abono.previousInstallmentsSnapshot == null
                  ? null
                  : jsonEncode(abono.previousInstallmentsSnapshot!
                      .map((i) => i.toJson())
                      .toList()),
            ),
          ));
        }
      } else if (credit is CardCredit) {
        await (delete(cardMovements)
              ..where((m) => m.creditId.equals(credit.id)))
            .go();
        for (final mv in credit.movements) {
          await into(cardMovements).insert(CardMovementsCompanion.insert(
            creditId: credit.id,
            date: mv.date,
            type: mv.type,
            amount: mv.amount,
            note: Value(mv.note),
            advanceInstallments: Value(mv.advanceInstallments),
            advanceInterestRate: Value(mv.advanceInterestRate),
            advanceInterestRateType: Value(mv.advanceInterestRateType),
            advanceCommission: Value(mv.advanceCommission),
            advanceFirstPaymentDate: Value(mv.advanceFirstPaymentDate),
            advanceDestination: Value(mv.advanceDestination),
            categoria: Value(mv.categoria),
            installmentIndex: Value(mv.installmentIndex),
            statementCutoff: Value(mv.statementCutoff),
            statementId: Value(mv.statementId),
            installmentPurchaseId: Value(mv.installmentPurchaseId),
          ));
        }
        await (delete(cardStatements)
              ..where((s) => s.creditId.equals(credit.id)))
            .go();
        for (final s in credit.statements) {
          await into(cardStatements).insert(CardStatementsCompanion.insert(
            id: s.id,
            creditId: credit.id,
            cutoffDate: s.cutoffDate,
            dueDate: s.dueDate,
            closingBalance: s.closingBalance,
            openingBalance: Value(s.openingBalance),
            paidAmount: Value(s.paidAmount),
            status: Value(s.status),
            createdAt: s.createdAt,
          ));
        }
        await (delete(installmentPurchases)
              ..where((p) => p.creditId.equals(credit.id)))
            .go();
        for (final p in credit.installmentPurchases) {
          await into(installmentPurchases)
              .insert(InstallmentPurchasesCompanion.insert(
            id: p.id,
            creditId: credit.id,
            purchaseDate: p.purchaseDate,
            totalAmount: p.totalAmount,
            installments: p.installments,
            perInstallmentAmount: p.perInstallmentAmount,
            lastInstallmentAmount: p.lastInstallmentAmount,
            note: Value(p.note),
            categoria: Value(p.categoria),
            installmentsBilled: Value(p.installmentsBilled),
            createdAt: p.createdAt,
          ));
        }
      }
    });
  }

  // --- PagosRealizados API -------------------------------------------------

  Future<void> insertPagoRealizado(PagoRealizado pago) async {
    await into(pagosRealizados).insert(PagosRealizadosCompanion.insert(
      creditId: pago.creditId,
      fecha: pago.fecha,
      monto: pago.monto,
      tipo: pago.tipo,
      numeroCuota: Value(pago.numeroCuota),
      nota: Value(pago.nota),
    ));
  }

  Future<List<PagoRealizado>> loadPagosRealizados(String creditId) async {
    final rows = await (select(pagosRealizados)
          ..where((p) => p.creditId.equals(creditId))
          ..orderBy([(p) => OrderingTerm.asc(p.rowId)]))
        .get();
    return rows
        .map((r) => PagoRealizado(
              rowId: r.rowId,
              creditId: r.creditId,
              fecha: r.fecha,
              monto: r.monto,
              tipo: r.tipo,
              numeroCuota: r.numeroCuota,
              nota: r.nota,
            ))
        .toList();
  }

  /// Batched variant of [loadPagosRealizados] for multiple credits at once,
  /// avoiding one query per credit. Grouped by `creditId`; each group keeps
  /// `rowId` ascending order, matching the per-credit method's ordering.
  Future<Map<String, List<PagoRealizadoRow>>> loadPagosRealizadosForCredits(
    List<String> creditIds,
  ) async {
    if (creditIds.isEmpty) return {};
    final rows = await (select(pagosRealizados)
          ..where((p) => p.creditId.isIn(creditIds))
          ..orderBy([(p) => OrderingTerm.asc(p.rowId)]))
        .get();
    final porCredito = <String, List<PagoRealizadoRow>>{};
    for (final r in rows) {
      (porCredito[r.creditId] ??= []).add(r);
    }
    return porCredito;
  }

  Future<void> deletePagoRealizado(int rowId) async {
    await (delete(pagosRealizados)..where((p) => p.rowId.equals(rowId))).go();
  }

  // -------------------------------------------------------------------------

  // --- Finance Accounts ---

  Future<List<FinanceAccountRow>> getFinanceAccounts({bool incluirArchivadas = false}) {
    final q = select(financeAccounts);
    if (!incluirArchivadas) q.where((t) => t.activa.equals(true));
    return q.get();
  }

  /// Busca una cuenta por id sin traer toda la tabla — reemplaza el patrón
  /// `getFinanceAccounts(...).where((c) => c.id == id).firstOrNull` que
  /// escaneaba la tabla completa solo para encontrar una fila.
  Future<FinanceAccountRow?> getFinanceAccountById(String id) =>
      (select(financeAccounts)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Saldo/ingresos/gastos/reservado de TODAS las cuentas en una sola
  /// pasada — reemplaza N llamadas individuales (antes: 3×N queries para
  /// N cuentas visibles en la pantalla de registros, una por tarjeta más
  /// una del encabezado global).
  Future<Map<String, ({double saldo, double saldoSinTransferencias, double ingresos, double gastos, double reservado})>>
      getAllFinanceAccountBalancesRaw() async {
    final cuentas = await getFinanceAccounts(incluirArchivadas: true);
    final todasLasTx = await select(financeTransactions).get();
    final todasLasReservas = await select(financeReservations).get();

    final resultado = <String,
        ({double saldo, double saldoSinTransferencias, double ingresos, double gastos, double reservado})>{};
    for (final cuenta in cuentas) {
      final txsInvolucradas = todasLasTx.where((t) =>
          t.accountId == cuenta.id || t.transferToAccountId == cuenta.id);
      final txs = txsInvolucradas.map(FinanceTransaction.fromRow).toList();
      final saldo = calcularSaldo(
          saldoInicial: cuenta.saldoInicial, txsInvolucradas: txs, libroId: cuenta.id);
      final ig = calcularIngresosGastos(txs, cuenta.id);
      final reservado = totalReservado(
          todasLasReservas.where((r) => r.accountId == cuenta.id).toList());
      resultado[cuenta.id] = (
        saldo: saldo,
        saldoSinTransferencias: cuenta.saldoInicial + ig.ingresos - ig.gastos,
        ingresos: ig.ingresos,
        gastos: ig.gastos,
        reservado: reservado,
      );
    }
    return resultado;
  }

  Future<void> archiveFinanceAccount(String id) =>
      (update(financeAccounts)..where((t) => t.id.equals(id)))
          .write(const FinanceAccountsCompanion(activa: Value(false)));

  Future<void> reactivateFinanceAccount(String id) =>
      (update(financeAccounts)..where((t) => t.id.equals(id)))
          .write(const FinanceAccountsCompanion(activa: Value(true)));

  Future<int> countTransactionsForAccount(String accountId) async {
    final query = selectOnly(financeTransactions)
      ..addColumns([financeTransactions.id.count()])
      ..where(financeTransactions.accountId.equals(accountId) |
          financeTransactions.transferToAccountId.equals(accountId));
    final row = await query.getSingle();
    return row.read(financeTransactions.id.count()) ?? 0;
  }

  Future<void> deleteFinanceAccountSafely(String id) async {
    final count = await countTransactionsForAccount(id);
    if (count > 0) throw AccountHasTransactionsException(count);
    // Una meta 'finalizada'/'cancelada' ya cerró su reserva (Planificación
    // v2, flujo de cierre) — solo una meta 'activa'/'pausada' sigue
    // comprometiendo el saldo de esta cuenta y debe bloquear el borrado.
    final reservations = (await getFinanceReservations(id))
        .where((r) => r.estado == 'activa' || r.estado == 'pausada')
        .toList();
    if (reservations.isNotEmpty) {
      throw AccountHasTransactionsException(reservations.length);
    }
    await deleteFinanceAccount(id);
  }

  /// Borrado físico definitivo: elimina las transacciones donde esta cuenta
  /// es el origen, las reservas asociadas (FK onDelete: restrict haría
  /// fallar el borrado de la cuenta si quedaran reservas) y luego la cuenta.
  /// Las transacciones donde esta cuenta era el destino de una transferencia
  /// (transferToAccountId) quedan con ese campo en null por el FK
  /// onDelete: setNull — se conservan como ingreso/gasto normal del otro
  /// lado, pero pierden la referencia de destino. Solo se invoca tras
  /// confirmación explícita del usuario.
  Future<void> deleteFinanceAccountAndHistory(String id) => transaction(() async {
        await (delete(financeTransactions)..where((t) => t.accountId.equals(id))).go();
        await (delete(financeReservations)..where((r) => r.accountId.equals(id))).go();
        await deleteFinanceAccount(id);
      });

  Future<void> upsertFinanceAccount(FinanceAccountsCompanion row) =>
      into(financeAccounts).insertOnConflictUpdate(row);

  Future<void> deleteFinanceAccount(String id) =>
      (delete(financeAccounts)..where((t) => t.id.equals(id))).go();

  Future<void> clearFinanceAccountFavoritos() async {
    await (update(financeAccounts)..where((_) => const Constant(true)))
        .write(const FinanceAccountsCompanion(esFavorito: Value(false)));
  }

  // --- Finance Categories ---

  Future<List<FinanceCategoryRow>> getFinanceCategories() =>
      select(financeCategories).get();

  Future<void> upsertFinanceCategory(FinanceCategoriesCompanion row) =>
      into(financeCategories).insertOnConflictUpdate(row);

  /// Oculta una categoría personalizada (archivada=true, igual patrón que
  /// archiveFinanceAccount) — nunca un borrado físico: las transacciones
  /// existentes que la usan deben seguir mostrándola en su historial. Solo
  /// aplica a categorías personalizadas (las predeterminadas viven en
  /// `catalogoFinanzas`, en memoria, nunca en esta tabla — no hay fila que
  /// archivar para ellas). Si [id] es una categoría padre, sus
  /// subcategorías personalizadas se archivan en cascada: de lo contrario
  /// quedarían huérfanas (nunca aparecerían bajo ningún padre visible) sin
  /// estar realmente eliminadas.
  Future<void> archiveFinanceCategory(String id) async {
    await (update(financeCategories)..where((t) => t.id.equals(id)))
        .write(const FinanceCategoriesCompanion(archivada: Value(true)));
    await (update(financeCategories)..where((t) => t.parentId.equals(id)))
        .write(const FinanceCategoriesCompanion(archivada: Value(true)));
  }

  // --- Finance Transactions ---

  Future<List<FinanceTransactionRow>> getFinanceTransactions({
    String? accountId,
    String? mes, // 'YYYY-MM'
  }) async {
    final query = select(financeTransactions);
    query.where((t) {
      Expression<bool> cond = const Constant(true);
      if (accountId != null) cond = cond & t.accountId.equals(accountId);
      if (mes != null) cond = cond & t.fecha.like('$mes%');
      return cond;
    });
    query.orderBy([(t) => OrderingTerm.desc(t.fecha)]);
    return query.get();
  }

  Future<void> upsertFinanceTransaction(FinanceTransactionsCompanion row) =>
      into(financeTransactions).insertOnConflictUpdate(row);

  Future<void> deleteFinanceTransaction(String id) =>
      (delete(financeTransactions)..where((t) => t.id.equals(id))).go();

  // --- Finance Places ---

  Future<List<FinancePlaceRow>> getFinancePlaces() =>
      (select(financePlaces)..orderBy([(t) => OrderingTerm.desc(t.usados)])).get();

  Future<void> upsertFinancePlace(FinancePlacesCompanion place) =>
      into(financePlaces).insertOnConflictUpdate(place);

  // --- Finance Templates ---

  Future<List<FinanceTemplateRow>> getFinanceTemplates({String? tipo}) {
    final q = select(financeTemplates);
    if (tipo != null) q.where((t) => t.tipo.equals(tipo));
    return q.get();
  }

  Future<void> upsertFinanceTemplate(FinanceTemplatesCompanion template) =>
      into(financeTemplates).insertOnConflictUpdate(template);

  Future<void> deleteFinanceTemplate(String id) =>
      (delete(financeTemplates)..where((t) => t.id.equals(id))).go();

  // --- Finance Transactions by libro ---

  Future<List<FinanceTransactionRow>> getFinanceTransactionsByLibro({
    required String libroId,
    String? mes, // 'YYYY-MM'
    String? tipo, // 'ingreso'|'gasto'|null
    bool ascending = false,
  }) {
    final q = select(financeTransactions)
      ..where((t) => t.accountId.equals(libroId));
    if (mes != null) q.where((t) => t.fecha.like('$mes%'));
    if (tipo != null) q.where((t) => t.tipo.equals(tipo));
    q.orderBy([(t) => ascending
        ? OrderingTerm.asc(t.fecha)
        : OrderingTerm.desc(t.fecha)]);
    return q.get();
  }

  /// Igual que [getFinanceTransactionsByLibro] pero incluye también las
  /// transferencias cuyo destino es [libroId] — necesario para que el
  /// registro destino vea el dinero que recibió.
  Future<List<FinanceTransactionRow>> getFinanceTransactionsInvolvingLibro({
    required String libroId,
    String? mes,
    String? tipo, // 'ingreso'|'gasto'|null
    String? categoryId,
    bool ascending = false,
  }) {
    final q = select(financeTransactions)
      ..where((t) =>
          t.accountId.equals(libroId) | t.transferToAccountId.equals(libroId));
    if (mes != null) q.where((t) => t.fecha.like('$mes%'));
    if (tipo != null) q.where((t) => t.tipo.equals(tipo));
    // Filtrar en SQL en vez de traer todo el historial y filtrar en Dart
    // después (como hacía finanzasLibroTxProvider) — para un registro con
    // historial largo, evita releer todas las transacciones en cada
    // rebuild solo para descartar la mayoría por categoría.
    if (categoryId != null) q.where((t) => t.categoryId.equals(categoryId));
    q.orderBy([(t) => ascending
        ? OrderingTerm.asc(t.fecha)
        : OrderingTerm.desc(t.fecha)]);
    return q.get();
  }

  /// Ingresos/gastos de [mes] sumados sobre todas las cuentas activas en una
  /// sola consulta (SUM...GROUP BY en SQLite) — reemplaza el patrón N+1 que
  /// antes consultaba transacciones cuenta por cuenta y sumaba en Dart.
  /// Igual que [calcularIngresosGastos]: una transferencia nunca cuenta.
  Future<({double ingresos, double gastos})> getFinanceGlobalPeriodSummary(
    String mes,
  ) async {
    final montoSum = financeTransactions.monto.sum();
    final query = selectOnly(financeTransactions)
      ..addColumns([financeTransactions.tipo, montoSum])
      ..join([
        innerJoin(
          financeAccounts,
          financeAccounts.id.equalsExp(financeTransactions.accountId),
        ),
      ])
      ..where(
        financeAccounts.activa.equals(true) &
            financeTransactions.fecha.like('$mes%') &
            financeTransactions.tipo.isIn(const ['ingreso', 'gasto']),
      )
      ..groupBy([financeTransactions.tipo]);

    var ingresos = 0.0;
    var gastos = 0.0;
    for (final row in await query.get()) {
      final tipo = row.read(financeTransactions.tipo);
      final total = row.read(montoSum) ?? 0.0;
      if (tipo == 'ingreso') ingresos = total;
      if (tipo == 'gasto') gastos = total;
    }
    return (ingresos: ingresos, gastos: gastos);
  }

  // --- Finance Budgets ---

  /// Todos los presupuestos de todos los meses — usado por el respaldo
  /// (`exportFinanceBackup`), que necesita el historial completo y no solo
  /// el de un (anio, mes) puntual.
  Future<List<FinanceBudgetRow>> getAllFinanceBudgets() =>
      select(financeBudgets).get();

  Future<List<FinanceBudgetRow>> getFinanceBudgets(int anio, int mes) =>
      (select(financeBudgets)
            ..where((t) => t.anio.equals(anio) & t.mes.equals(mes)))
          .get();

  Future<FinanceBudgetRow?> getFinanceBudgetFor(String categoryId, int anio, int mes) =>
      (select(financeBudgets)
            ..where((t) =>
                t.categoryId.equals(categoryId) & t.anio.equals(anio) & t.mes.equals(mes)))
          .getSingleOrNull();

  // La identidad de negocio de un presupuesto es (categoryId, anio, mes), no
  // `rowId` (autoincrement, nunca lo conoce la UI al crear/editar) —
  // `insertOnConflictUpdate` por sí solo siempre insertaría una fila nueva.
  // Por eso se busca primero la fila existente y se actualiza por su rowId.
  Future<void> upsertFinanceBudget(FinanceBudgetsCompanion row) async {
    final existente = await getFinanceBudgetFor(row.categoryId.value, row.anio.value, row.mes.value);
    if (existente != null) {
      await (update(financeBudgets)..where((t) => t.rowId.equals(existente.rowId)))
          .write(FinanceBudgetsCompanion(montoLimite: row.montoLimite, autoRepetir: row.autoRepetir));
    } else {
      await into(financeBudgets).insert(row);
    }
  }

  Future<void> deleteFinanceBudget(int rowId) =>
      (delete(financeBudgets)..where((t) => t.rowId.equals(rowId))).go();

  /// Copia SIN preguntar al mes [anio]/[mes] los presupuestos del mes
  /// anterior más reciente que tengan `autoRepetir=true` y que todavía no
  /// existan en el mes destino — el opt-in ya quedó dado por el usuario al
  /// marcar esa casilla en el presupuesto. Los que NO tienen el flag ya no
  /// se repiten de ninguna forma: el usuario decidió no marcarlos. El flag
  /// viaja con la copia, para que siga repitiéndose solo los meses
  /// siguientes. Nunca toca un mes ya pasado respecto a hoy.
  Future<void> asegurarPresupuestosAutomaticos(int anio, int mes) async {
    final hoy = DateTime.now();
    if (DateTime(anio, mes).isBefore(DateTime(hoy.year, hoy.month))) return;

    final actuales = await getFinanceBudgets(anio, mes);
    final idsExistentes = actuales.map((b) => b.categoryId).toSet();

    // Antes: hasta 24 queries secuenciales (una por mes anterior) buscando
    // el primero con datos. Ahora: una sola query trae TODOS los
    // presupuestos autoRepetir de meses anteriores; el más reciente
    // (anio, mes) entre ellos es el que se copia — misma semántica, una
    // sola consulta en vez de hasta 24.
    final candidatos = await (select(financeBudgets)
          ..where((t) =>
              t.autoRepetir.equals(true) &
              (t.anio.isSmallerThanValue(anio) |
                  (t.anio.equals(anio) & t.mes.isSmallerThanValue(mes)))))
        .get();
    if (candidatos.isEmpty) return;

    final masReciente = candidatos.reduce((a, b) {
      final claveA = a.anio * 12 + a.mes;
      final claveB = b.anio * 12 + b.mes;
      return claveB > claveA ? b : a;
    });
    final delAnterior = candidatos.where(
        (b) => b.anio == masReciente.anio && b.mes == masReciente.mes);

    for (final b in delAnterior) {
      if (idsExistentes.contains(b.categoryId)) continue;
      await into(financeBudgets).insert(FinanceBudgetsCompanion.insert(
        categoryId: b.categoryId,
        anio: anio,
        mes: mes,
        montoLimite: b.montoLimite,
        autoRepetir: const Value(true),
      ));
    }
  }

  // --- Finance Reservations ---

  Future<List<FinanceReservationRow>> getFinanceReservations(String accountId) =>
      (select(financeReservations)..where((r) => r.accountId.equals(accountId))).get();

  /// Todas las metas/reservas de todos los registros — para la vista global
  /// de Planificación > Metas, que no está anidada dentro de un registro.
  Future<List<FinanceReservationRow>> getAllFinanceReservations() =>
      select(financeReservations).get();

  Future<void> upsertFinanceReservation(FinanceReservationsCompanion row) =>
      into(financeReservations).insertOnConflictUpdate(row);

  Future<void> deleteFinanceReservation(String id) =>
      (delete(financeReservations)..where((r) => r.id.equals(id))).go();

  // --- Historial de movimientos de meta (Planificación v2) ---

  Future<void> insertFinanceGoalMovement(FinanceGoalMovementsCompanion row) =>
      into(financeGoalMovements).insert(row);

  Future<List<FinanceGoalMovementRow>> getFinanceGoalMovements(String goalId) =>
      (select(financeGoalMovements)
            ..where((t) => t.goalId.equals(goalId))
            ..orderBy([(t) => OrderingTerm.desc(t.fecha)]))
          .get();

  /// Todo el historial de aportes/retiros de TODAS las metas — usado por el
  /// respaldo, que no puede pedirlo meta por meta (no conoce los ids antes
  /// de leer `getAllFinanceReservations`, y sería una query por meta).
  Future<List<FinanceGoalMovementRow>> getAllFinanceGoalMovements() =>
      select(financeGoalMovements).get();

  // --- Respaldo del módulo Finanzas ----------------------------------------
  // El respaldo histórico (export_import.dart) solo cubría Créditos y Cupo
  // Comercial — Finanzas (cuentas, categorías, transacciones, presupuestos,
  // metas, plantillas, lugares) nunca se incluía, así que restaurar un
  // backup en otro dispositivo perdía todo lo registrado ahí. Acá se arma/
  // restaura ese bloque completo como mapas planos (no a través de
  // FinanceAccount/FinanceCategory/... porque esos modelos son para la UI,
  // no todos cubren cada columna — ej. FinanceBudget.toJson no tiene
  // autoRepetir) para no perder ningún dato en el viaje.
  Future<Map<String, dynamic>> exportFinanceBackup() async {
    final accounts = await getFinanceAccounts(incluirArchivadas: true);
    final categories = await getFinanceCategories();
    final transactions = await getFinanceTransactions();
    final places = await getFinancePlaces();
    final templates = await getFinanceTemplates();
    final budgets = await getAllFinanceBudgets();
    final reservations = await getAllFinanceReservations();
    final goalMovements = await getAllFinanceGoalMovements();

    return {
      'accounts': accounts.map((r) => FinanceAccount.fromRow(r).toJson()).toList(),
      'categories': categories.map((r) => FinanceCategory.fromRow(r).toJson()).toList(),
      'transactions': transactions.map((r) => FinanceTransaction.fromRow(r).toJson()).toList(),
      'places': places.map((r) => FinancePlace.fromRow(r).toJson()).toList(),
      'templates': templates.map((r) => FinanceTemplate.fromRow(r).toJson()).toList(),
      'budgets': budgets.map((r) => {
            'categoryId': r.categoryId,
            'anio': r.anio,
            'mes': r.mes,
            'montoLimite': r.montoLimite,
            'autoRepetir': r.autoRepetir,
          }).toList(),
      'reservations': reservations.map((r) => {
            'id': r.id,
            'accountId': r.accountId,
            'nombre': r.nombre,
            'monto': r.monto,
            'creadaEn': r.creadaEn,
            'montoObjetivo': r.montoObjetivo,
            'fechaLimite': r.fechaLimite,
            'estado': r.estado,
            'modalidad': r.modalidad,
          }).toList(),
      'goalMovements': goalMovements.map((r) => {
            'id': r.id,
            'goalId': r.goalId,
            'tipo': r.tipo,
            'monto': r.monto,
            'fecha': r.fecha,
            'saldoResultante': r.saldoResultante,
          }).toList(),
    };
  }

  /// Reemplaza TODO el contenido de Finanzas por lo que trae [data] (mismo
  /// mapa que arma `exportFinanceBackup`) — mismo criterio "reemplazar todo"
  /// que ya usa el import de Créditos, no un merge. `data == null` significa
  /// un backup viejo sin bloque de Finanzas: no se toca nada (nunca se borra
  /// Finanzas por restaurar un backup que jamás la incluyó).
  ///
  /// Orden de inserción pensado para las FK reales de este esquema:
  /// `FinanceCategories.parentId` se auto-referencia (se inserta en dos
  /// pasadas: primero todas sin padre, después se actualiza el padre, para
  /// no depender del orden en que vengan en el JSON); `FinanceTransactions`
  /// y `FinanceGoalMovements` dependen de `FinanceReservations.id` (vía
  /// `goalId`), así que las metas se insertan antes que ambas.
  Future<void> restoreFinanceBackup(Map<String, dynamic>? data) async {
    if (data == null) return;
    final accounts = (data['accounts'] as List? ?? const [])
        .map((e) => FinanceAccount.fromJson(e as Map<String, dynamic>))
        .toList();
    final categories = (data['categories'] as List? ?? const [])
        .map((e) => FinanceCategory.fromJson(e as Map<String, dynamic>))
        .toList();
    final transactions = (data['transactions'] as List? ?? const [])
        .map((e) => FinanceTransaction.fromJson(e as Map<String, dynamic>))
        .toList();
    final places = (data['places'] as List? ?? const [])
        .map((e) => FinancePlace.fromJson(e as Map<String, dynamic>))
        .toList();
    final templates = (data['templates'] as List? ?? const [])
        .map((e) => FinanceTemplate.fromJson(e as Map<String, dynamic>))
        .toList();
    final budgets = (data['budgets'] as List? ?? const []).cast<Map<String, dynamic>>();
    final reservations = (data['reservations'] as List? ?? const []).cast<Map<String, dynamic>>();
    final goalMovements = (data['goalMovements'] as List? ?? const []).cast<Map<String, dynamic>>();

    await transaction(() async {
      // Orden de borrado: inverso al de inserción (dependientes primero).
      await delete(financeGoalMovements).go();
      await delete(financeTransactions).go();
      await delete(financeReservations).go();
      await delete(financeBudgets).go();
      await delete(financeTemplates).go();
      await delete(financePlaces).go();
      await delete(financeCategories).go();
      await delete(financeAccounts).go();

      for (final a in accounts) {
        await into(financeAccounts).insert(FinanceAccountsCompanion.insert(
          id: a.id,
          nombre: a.nombre,
          tipo: a.tipo,
          icono: a.icono,
          color: a.color,
          saldoInicial: Value(a.saldoInicial),
          activa: Value(a.activa),
          orden: Value(a.orden),
          esFavorito: Value(a.esFavorito),
          descripcion: Value(a.descripcion),
        ));
      }

      // Primera pasada sin parentId — ver nota de arriba.
      for (final c in categories) {
        await into(financeCategories).insert(FinanceCategoriesCompanion.insert(
          id: c.id,
          nombre: c.nombre,
          icono: c.icono,
          color: c.color,
          tipo: c.tipo,
          archivada: Value(c.archivada),
        ));
      }
      for (final c in categories) {
        if (c.parentId == null) continue;
        await (update(financeCategories)..where((t) => t.id.equals(c.id)))
            .write(FinanceCategoriesCompanion(parentId: Value(c.parentId)));
      }

      for (final r in reservations) {
        await into(financeReservations).insert(FinanceReservationsCompanion.insert(
          id: r['id'] as String,
          accountId: Value(r['accountId'] as String?),
          nombre: r['nombre'] as String,
          monto: (r['monto'] as num).toDouble(),
          creadaEn: r['creadaEn'] as String,
          montoObjetivo: Value((r['montoObjetivo'] as num?)?.toDouble() ?? 0),
          fechaLimite: Value(r['fechaLimite'] as String?),
          estado: Value(r['estado'] as String? ?? 'activa'),
          modalidad: Value(r['modalidad'] as String? ?? 'vinculada'),
        ));
      }

      for (final t in transactions) {
        await into(financeTransactions).insert(FinanceTransactionsCompanion.insert(
          id: t.id,
          accountId: t.accountId,
          categoryId: t.categoryId,
          tipo: t.tipo,
          monto: t.monto,
          fecha: t.fecha,
          nota: Value(t.nota),
          esRecurrente: Value(t.esRecurrente),
          recurrenciaConfig: Value(t.recurrenciaConfig),
          personaSitio: Value(t.personaSitio),
          hora: Value(t.hora),
          transferToAccountId: Value(t.transferToAccountId),
          revisionNota: Value(t.revisionNota),
          cargaPresupuestoCategoryId: Value(t.cargaPresupuestoCategoryId),
          goalId: Value(t.goalId),
        ));
      }

      for (final g in goalMovements) {
        await into(financeGoalMovements).insert(FinanceGoalMovementsCompanion.insert(
          id: g['id'] as String,
          goalId: g['goalId'] as String,
          tipo: g['tipo'] as String,
          monto: (g['monto'] as num).toDouble(),
          fecha: g['fecha'] as String,
          saldoResultante: (g['saldoResultante'] as num).toDouble(),
        ));
      }

      for (final t in templates) {
        await into(financeTemplates).insert(FinanceTemplatesCompanion.insert(
          id: t.id,
          nombre: t.nombre,
          libroId: Value(t.libroId),
          categoryId: t.categoryId,
          tipo: t.tipo,
          monto: Value(t.monto),
          personaSitio: Value(t.personaSitio),
          nota: Value(t.nota),
        ));
      }

      for (final p in places) {
        await into(financePlaces).insert(FinancePlacesCompanion.insert(
          id: p.id,
          nombre: p.nombre,
          usados: Value(p.usados),
        ));
      }

      for (final b in budgets) {
        await into(financeBudgets).insert(FinanceBudgetsCompanion.insert(
          categoryId: b['categoryId'] as String,
          anio: b['anio'] as int,
          mes: b['mes'] as int,
          montoLimite: (b['montoLimite'] as num).toDouble(),
          autoRepetir: Value(b['autoRepetir'] as bool? ?? false),
        ));
      }
    });
  }

  // -------------------------------------------------------------------------

  /// Deletes [creditId] and (via FK cascade) all its installments/movements.
  Future<void> deleteCredit(String creditId) =>
      (delete(credits)..where((c) => c.id.equals(creditId))).go();

  /// Deletes everything (clearAllData, app.js ~L1660-1669), including
  /// commercial quotas — a wipe must not leave orphaned cupo cards behind.
  Future<void> clearAllData() async {
    await transaction(() async {
      await delete(installments).go();
      await delete(cardMovements).go();
      await delete(cardStatements).go();
      await delete(installmentPurchases).go();
      await delete(loanAbonos).go();
      await delete(pagosRealizados).go();
      await delete(credits).go();
      await delete(commercialQuotas).go();
    });
  }

  /// Replaces both the credits and commercial-quotas tables with
  /// [newCredits]/[newQuotas] in a single transaction — a backup restore
  /// must never leave the database with some rows cleared and others not
  /// inserted (e.g. on a mid-restore FK failure). A credit whose `quotaId`
  /// doesn't match any of [newQuotas] has it nulled out instead of failing
  /// the whole restore (defends against a backup file edited by hand, or a
  /// future backup format that dropped a quota some credit still points
  /// to).
  Future<void> replaceAllData(
      List<Credit> newCredits, List<CommercialQuota> newQuotas) async {
    final quotaIds = newQuotas.map((q) => q.id).toSet();
    await transaction(() async {
      await delete(installments).go();
      await delete(cardMovements).go();
      await delete(cardStatements).go();
      await delete(installmentPurchases).go();
      await delete(loanAbonos).go();
      await delete(pagosRealizados).go();
      await delete(credits).go();
      await delete(commercialQuotas).go();
      for (final q in newQuotas) {
        await upsertCommercialQuota(q);
      }
      for (final c in newCredits) {
        // Clear orphaned quotaId on both LoanCredit and CardCredit — a credit
        // referencing a quota that isn't in this backup would fail the FK
        // constraint (credits.quotaId → commercialQuotas.id) and silently
        // mis-group the credit. Nullifying it lets it render as a standalone
        // credit instead.
        if (c is CardCredit && c.quotaId != null && !quotaIds.contains(c.quotaId)) {
          c.quotaId = null;
        } else if (c is LoanCredit && c.quotaId != null && !quotaIds.contains(c.quotaId)) {
          c.quotaId = null;
        }
        await upsertCredit(c);
      }
    });
  }
}

class FinanceHistoricalAudit {
  final int reconstruibles;
  final int dudosas;
  final int noReconstruibles;
  final List<String> idsDudosos;
  const FinanceHistoricalAudit({
    required this.reconstruibles,
    required this.dudosas,
    required this.noReconstruibles,
    required this.idsDudosos,
  });
}

/// Clasifica las transacciones tipo 'transferencia' existentes:
/// - reconstruible: tiene transferToAccountId no nulo y ese registro existe
///   y es distinto del origen — el fix de cálculo (Tasks 2-4) ya la hace
///   funcionar correctamente sin modificar datos.
/// - dudosa: transferToAccountId nulo, o apunta a un registro que ya no
///   existe, o es igual al origen (dato corrupto de antes de esta fase).
/// No modifica nada — solo cuenta y lista.
Future<FinanceHistoricalAudit> auditarTransferenciasHistoricas(AppDatabase db) async {
  final todas = await (db.select(db.financeTransactions)
        ..where((t) => t.tipo.equals('transferencia')))
      .get();
  final cuentas = (await db.getFinanceAccounts(incluirArchivadas: true))
      .map((c) => c.id)
      .toSet();

  var reconstruibles = 0;
  final dudosas = <String>[];
  for (final t in todas) {
    final destino = t.transferToAccountId;
    final esValida = destino != null && destino != t.accountId && cuentas.contains(destino);
    if (esValida) {
      reconstruibles++;
    } else {
      dudosas.add(t.id);
    }
  }
  return FinanceHistoricalAudit(
    reconstruibles: reconstruibles,
    dudosas: dudosas.length,
    noReconstruibles: 0,
    idsDudosos: dudosas,
  );
}

/// Marca con revisionNota (sin tocar monto/fecha/cuentas) las transferencias
/// dudosas detectadas por [auditarTransferenciasHistoricas]. Idempotente:
/// si ya tienen la nota, no se vuelve a escribir.
Future<void> aplicarSenalamientoTransferenciasDudosas(AppDatabase db) async {
  final audit = await auditarTransferenciasHistoricas(db);
  for (final id in audit.idsDudosos) {
    final fila = await (db.select(db.financeTransactions)..where((t) => t.id.equals(id)))
        .getSingle();
    if (fila.revisionNota != null) continue;
    await (db.update(db.financeTransactions)..where((t) => t.id.equals(id))).write(
      const FinanceTransactionsCompanion(
        revisionNota: Value(
          'Transferencia histórica sin destino verificable — revisar manualmente.',
        ),
      ),
    );
  }
}

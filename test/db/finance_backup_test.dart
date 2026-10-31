import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krezium/data/db/database.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

void main() {
  test('exportFinanceBackup -> restoreFinanceBackup conserva todo el módulo Finanzas', () async {
    final origen = _db();

    await origen.upsertFinanceAccount(FinanceAccountsCompanion.insert(
      id: 'cta_1', nombre: 'Efectivo', tipo: 'efectivo', icono: 'wallet', color: '#22C55E',
    ));
    // Categoría padre personalizada + subcategoría — ejercita el caso que
    // rompía el orden de inserción (la FK de parentId exige que el padre ya
    // exista como fila antes de insertar la hija).
    await origen.upsertFinanceCategory(FinanceCategoriesCompanion.insert(
      id: 'cat_padre', nombre: 'Mascotas', icono: 'pets', color: '#F97316', tipo: 'gasto',
    ));
    await origen.upsertFinanceCategory(FinanceCategoriesCompanion.insert(
      id: 'cat_hija', nombre: 'Veterinario', icono: 'pets', color: '#F97316', tipo: 'gasto',
      parentId: const Value('cat_padre'),
    ));
    await origen.upsertFinanceReservation(FinanceReservationsCompanion.insert(
      id: 'meta_1', accountId: const Value('cta_1'), nombre: 'Vacaciones',
      monto: 50000, creadaEn: '2026-01-01T00:00:00.000',
    ));
    await origen.upsertFinanceTransaction(FinanceTransactionsCompanion.insert(
      id: 'tx_1', accountId: 'cta_1', categoryId: 'cat_hija', tipo: 'gasto',
      monto: 30000, fecha: '2026-10-01',
    ));
    await origen.upsertFinanceTransaction(FinanceTransactionsCompanion.insert(
      id: 'tx_meta', accountId: 'cta_1', categoryId: '_meta_ahorro', tipo: 'meta_aporte',
      monto: 50000, fecha: '2026-01-01', goalId: const Value('meta_1'),
    ));
    await origen.insertFinanceGoalMovement(FinanceGoalMovementsCompanion.insert(
      id: 'mov_1', goalId: 'meta_1', tipo: 'aporte', monto: 50000,
      fecha: '2026-01-01T00:00:00.000', saldoResultante: 50000,
    ));
    await origen.upsertFinanceTemplate(FinanceTemplatesCompanion.insert(
      id: 'tpl_1', nombre: 'Café', categoryId: 'cat_hija', tipo: 'gasto', monto: const Value(5000),
    ));
    await origen.upsertFinancePlace(FinancePlacesCompanion.insert(id: 'lugar_1', nombre: 'Tienda'));
    await origen.upsertFinanceBudget(FinanceBudgetsCompanion.insert(
      categoryId: 'cat_padre', anio: 2026, mes: 10, montoLimite: 100000,
      autoRepetir: const Value(true),
    ));

    final backup = await origen.exportFinanceBackup();
    await origen.close();

    final destino = _db();
    await destino.restoreFinanceBackup(backup);

    final cuentas = await destino.getFinanceAccounts(incluirArchivadas: true);
    expect(cuentas, hasLength(1));
    expect(cuentas.single.nombre, 'Efectivo');

    final categorias = await destino.getFinanceCategories();
    expect(categorias, hasLength(2));
    final hija = categorias.firstWhere((c) => c.id == 'cat_hija');
    expect(hija.parentId, 'cat_padre');

    final txs = await destino.getFinanceTransactions();
    expect(txs, hasLength(2));
    expect(txs.any((t) => t.id == 'tx_meta' && t.goalId == 'meta_1'), isTrue);

    final metas = await destino.getAllFinanceReservations();
    expect(metas, hasLength(1));
    expect(metas.single.nombre, 'Vacaciones');

    final movimientos = await destino.getFinanceGoalMovements('meta_1');
    expect(movimientos, hasLength(1));

    final plantillas = await destino.getFinanceTemplates();
    expect(plantillas, hasLength(1));
    expect(plantillas.single.monto, 5000);

    final lugares = await destino.getFinancePlaces();
    expect(lugares, hasLength(1));

    final presupuestos = await destino.getAllFinanceBudgets();
    expect(presupuestos, hasLength(1));
    expect(presupuestos.single.autoRepetir, isTrue);

    await destino.close();
  });

  test('restoreFinanceBackup(null) no toca los datos existentes de Finanzas', () async {
    final db = _db();
    await db.upsertFinanceAccount(FinanceAccountsCompanion.insert(
      id: 'cta_1', nombre: 'Efectivo', tipo: 'efectivo', icono: 'wallet', color: '#22C55E',
    ));

    // Un backup v5 o anterior nunca tuvo bloque `finance` — restaurarlo no
    // debe borrar lo que ya hay.
    await db.restoreFinanceBackup(null);

    final cuentas = await db.getFinanceAccounts();
    expect(cuentas, hasLength(1));
    await db.close();
  });
}

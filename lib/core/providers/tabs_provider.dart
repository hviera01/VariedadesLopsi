import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/tab_item.dart';

class TabsState {
  final List<TabItem> tabs;
  final int indiceActivo;

  TabsState({required this.tabs, required this.indiceActivo});
}

class TabsNotifier extends Notifier<TabsState> {
  @override
  TabsState build() {
    return TabsState(tabs: [], indiceActivo: 0);
  }

  void abrirTab(TabItem tab) {
    final existente = state.tabs.indexWhere((t) => t.id == tab.id);
    if (existente != -1) {
      state = TabsState(tabs: state.tabs, indiceActivo: existente);
      return;
    }
    final nuevaLista = [...state.tabs, tab];
    state = TabsState(tabs: nuevaLista, indiceActivo: nuevaLista.length - 1);
  }

  void cerrarTab(String id) {
    final index = state.tabs.indexWhere((t) => t.id == id);
    if (index == -1) return;
    final nuevaLista = [...state.tabs]..removeAt(index);
    // Se mantiene en pantalla la misma pestaña que estaba activa: si se
    // cerró una que estaba ANTES de la activa, la activa se corrió un lugar
    // a la izquierda. Si se cerró la activa, queda la de su izquierda.
    int nuevoIndice = state.indiceActivo;
    if (index < nuevoIndice || (index == nuevoIndice && nuevoIndice > 0)) {
      nuevoIndice--;
    }
    if (nuevoIndice >= nuevaLista.length) nuevoIndice = nuevaLista.length - 1;
    state = TabsState(
      tabs: nuevaLista,
      indiceActivo: nuevoIndice < 0 ? 0 : nuevoIndice,
    );
  }

  void seleccionarTab(int index) {
    state = TabsState(tabs: state.tabs, indiceActivo: index);
  }
}

final tabsProvider = NotifierProvider<TabsNotifier, TabsState>(TabsNotifier.new);
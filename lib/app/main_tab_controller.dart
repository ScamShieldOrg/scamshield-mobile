import 'package:flutter/foundation.dart';

import '../ui/shared/scamshield_navigation.dart';

class MainTabController extends ChangeNotifier {
  final List<ScamShieldTab> _tabHistory = <ScamShieldTab>[ScamShieldTab.check];
  final Set<ScamShieldTab> _mountedTabs = {ScamShieldTab.check};
  int _reportResetEpoch = 0;

  ScamShieldTab get currentTab => _tabHistory.last;
  bool get canPopTab => _tabHistory.length > 1;
  List<ScamShieldTab> get tabHistory =>
      List<ScamShieldTab>.unmodifiable(_tabHistory);
  int get reportResetEpoch => _reportResetEpoch;

  bool isTabMounted(ScamShieldTab tab) => _mountedTabs.contains(tab);

  void mountTab(ScamShieldTab tab) {
    if (tab == ScamShieldTab.menu) return;
    if (_mountedTabs.add(tab)) {
      notifyListeners();
    }
  }

  void selectTab(ScamShieldTab tab) {
    if (tab == ScamShieldTab.menu) return;
    final added = _mountedTabs.add(tab);
    if (currentTab != tab) {
      _tabHistory
        ..remove(tab)
        ..add(tab);
      notifyListeners();
    } else if (added) {
      notifyListeners();
    }
  }

  bool popTab() {
    if (_tabHistory.length <= 1) return false;
    _tabHistory.removeLast();
    _mountedTabs.add(_tabHistory.last);
    notifyListeners();
    return true;
  }

  void discardReportTab() {
    _mountedTabs.remove(ScamShieldTab.report);
    _reportResetEpoch++;
  }

  void resetProtectedTabs() {
    final hadProtected =
        currentTab != ScamShieldTab.check ||
        _tabHistory.length > 1 ||
        _mountedTabs.length > 1;
    _mountedTabs
      ..clear()
      ..add(ScamShieldTab.check);
    _tabHistory
      ..clear()
      ..add(ScamShieldTab.check);
    _reportResetEpoch++;
    if (hadProtected) {
      notifyListeners();
    }
  }
}

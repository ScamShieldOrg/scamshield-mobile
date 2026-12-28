import 'package:flutter/foundation.dart';

import '../ui/shared/scamshield_navigation.dart';

class MainTabController extends ChangeNotifier {
  ScamShieldTab _currentTab = ScamShieldTab.check;
  final Set<ScamShieldTab> _mountedTabs = {ScamShieldTab.check};
  int _reportResetEpoch = 0;

  ScamShieldTab get currentTab => _currentTab;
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
    if (_currentTab != tab || added) {
      _currentTab = tab;
      notifyListeners();
    }
  }

  void discardReportTab() {
    _mountedTabs.remove(ScamShieldTab.report);
    _reportResetEpoch++;
  }

  void resetProtectedTabs() {
    final hadProtected =
        _currentTab != ScamShieldTab.check || _mountedTabs.length > 1;
    _mountedTabs
      ..clear()
      ..add(ScamShieldTab.check);
    _currentTab = ScamShieldTab.check;
    _reportResetEpoch++;
    if (hadProtected) {
      notifyListeners();
    }
  }
}

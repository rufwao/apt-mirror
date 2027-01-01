# Experimental iOS 16 rootless tweaks (0.1.0~poc1)
このソースは初期PoCです。iPhone 13 / iOS 16.1 / Dopamine Rootlessを目標にしています。実機検証未実施。SpringBoardに注入するため、動作しない・誤作動・セーフモードの可能性があります。試す前にTweakの無効化方法を確認し、一つずつ導入してください。

- DockFit: 通常のSBDockViewのネイティブ背景だけを調整。Atriaのアイコンビューの矩形を採用。既存の透明度には触らない。親ビューのクリッピングやAtriaのレイアウト順序による問題は未検証。Floating Dock非対応。
- CCExit: CCUIModularControlCenterOverlayViewControllerのルートビューに限定したタップ・下端スワイプ認識。CCのバックドロップ等、操作領域でないと判定できる場合のみ。可視状態と閉鎖メソッドを実行時検査する。詳細モジュールが別の画面を占有する場合や純正ジェスチャーが優先される場合は効かない可能性あり。最初のPoCではメイン画面の余白も対象。スライダー・ボタン・スクロールへの干渉、二重閉鎖、ロック画面は実機確認が必要。
- 設定画面は次の段階。PoCは自動補正・タップ・スワイプが既定でON。任意の設定は以下をmobile userのPreferencesに作成してRespringする。インストール直後には作成不要。
  - /var/mobile/Library/Preferences/com.rufwao.dockfit.plist: Enabled (bool), Manual (bool), PaddingX/Y (number), Width/Height (number), OffsetX/Y (number)
  - /var/mobile/Library/Preferences/com.rufwao.ccexit.plist: Enabled, TapEnabled, SwipeEnabled (bool)
- 一時的に停止したい場合はChoicyでSpringBoardへの当該Tweak注入を無効化するか、Sileoから当該DEBを削除してRespring。起動が不安定ならDopamineのTweak Injection無効化状態で起動して削除。
- 対応範囲はiOS 16.xのみに限定する。RootHide、iPad、iOS 17以降・他のCC全面改造との互換性は未確認。
- 実機テスト順: DockFit 1段→2段、開閉・アイコンタップ、Atria編集、各サイズ変更。CCExitを単独導入し明るさ・音量・通信詳細・メディア・集中モード、アプリ復帰・ロック画面、通常CCの操作維持を確認。
- ビルド: macOS + Xcode + Theos + ldid + GNU Make + dpkg。双方を各フォルダで gmake package FINALPACKAGE=1 としてビルド。
- ホストロジックテスト: cc -std=c11 -Wall -Wextra -Werror tests/test_logic.c -lm -o /tmp/poc-test && /tmp/poc-test
- No external runtime network or telemetry. Build/packaging tests are not an iPhone runtime test.

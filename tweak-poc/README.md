# Experimental iOS 16 rootless tweaks (0.1.0~poc4)
このソースは初期PoCです。iPhone 13 / iOS 16.1 / Dopamine Rootlessを目標にしています。poc1は利用者の実機でDockFitの追従を確認。CCExitは未動作。poc2はDockFitの余白拡大・通常モジュールCCExit動作を確認。poc3はDockFitの画面下端修正とCCの音楽等の高速閉鎖を確認。Home詳細とSearch pill課題をpoc4で修正。SpringBoardに注入するため、動作しない・誤作動・セーフモードの可能性があります。試す前にTweakの無効化方法を確認し、一つずつ導入してください。

- DockFit: 通常のSBDockViewのネイティブ背景だけを調整。Atriaのアイコンビューの矩形を採用。既存の透明度には触らない。既定余白は横20pt、縦18pt。画面端6pt、ページドット・Search pillのブラー下5ptを境界として背景のみをクリップ。親ビューのクリッピングやAtriaのレイアウト順序による問題は未検証。Floating Dock非対応。
- CCExit: 実機ログに基づき、Focus・Mediaの空白コンテナとHomeの詳細画面にも対応を試みる。CCウィンドウ下端40pt内から上方向35ptで、指を離す前に閉鎖を要求。通常CCでの下端/空白操作と同等、実コントロールを除外。既定はCCウィンドウ内の純正閉鎖CAアニメーションを最大10倍速（最低約70ms）。AnimationSpeed=1で純正速度、NoAnimation=trueで省略。HomeのHUQuickControlCollectionViewとHUQuickControlContainerViewの空白を対象にし、実セル・スライダーを除外。診断ログは非同期、/var/mobile/Library/Logs/CCExit.log（最大約64 KiB、ローカルのみ、クラス名と判定のみ）。
- 設定画面は次の段階。PoCは自動補正・タップ・スワイプが既定でON。任意の設定は以下をmobile userのPreferencesに作成してRespringする。インストール直後には作成不要。
  - /var/mobile/Library/Preferences/com.rufwao.dockfit.plist: Enabled (bool), Manual (bool), PaddingX/Y (number), Width/Height (number), OffsetX/Y (number), ConstrainToScreen, AvoidPageDots (bool), ScreenInset (number)
  - /var/mobile/Library/Preferences/com.rufwao.ccexit.plist: Enabled, TapEnabled, SwipeEnabled, NoAnimation, Diagnostics (bool); AnimationSpeed (number, 1–20x) (bool、既定ON)
- 一時的に停止したい場合はChoicyでSpringBoardへの当該Tweak注入を無効化するか、Sileoから当該DEBを削除してRespring。起動が不安定ならDopamineのTweak Injection無効化状態で起動して削除。
- 対応範囲はiOS 16.xのみに限定する。RootHide、iPad、iOS 17以降・他のCC全面改造との互換性は未確認。
- 実機テスト順: DockFit 1段→2段、開閉・アイコンタップ、Atria編集、各サイズ変更。CCExitを単独導入し明るさ・音量・通信詳細・メディア・集中モード、アプリ復帰・ロック画面、通常CCの操作維持を確認。
- ビルド: macOS + Xcode + Theos + ldid + GNU Make + dpkg。双方を各フォルダで gmake package FINALPACKAGE=1 としてビルド。
- ホストロジックテスト: cc -std=c11 -Wall -Wextra -Werror tests/test_logic.c -lm -o /tmp/poc-test && /tmp/poc-test
- No external runtime network or telemetry. Build/packaging tests are not an iPhone runtime test.

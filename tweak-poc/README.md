# DockFit 0.1.0 / CCExit 0.1.1
初期の実用版。iPhone 13 / iOS 16.1 / Dopamine Rootlessを目標にしています。poc1は利用者の実機でDockFitの追従を確認。CCExitは未動作。poc2はDockFitの余白拡大・通常モジュールCCExit動作を確認。poc3はDockFitの画面下端修正とCCの音楽等の高速閉鎖を確認。poc4でHome詳細・Search pill対応を改善。0.1.0はアイコンを覆う上余白の下限と直結の閉鎖アニメを実装。SpringBoardに注入するため、動作しない・誤作動・セーフモードの可能性があります。試す前にTweakの無効化方法を確認し、一つずつ導入してください。

- DockFit: 通常のSBDockViewのネイティブ背景だけを調整。Atriaのアイコンビューの矩形を採用。既存の透明度には触らない。既定余白は横20pt、縦18pt。画面端6pt、ページドット・Search pillのブラー下5ptを境界として背景のみをクリップ。ただし上部アイコンを覆う最低8ptは残す。親ビューのクリッピングやAtriaのレイアウト順序による問題は未検証。Floating Dock非対応。
- CCExit: CCウィンドウのタッチを監視し、明確な空白タップや下端40ptから上14ptのジェスチャーを純正処理より先に認識する。ボタン・スライダー・実セルの操作を除外。瞬間的なCC画面のスナップショットをメモリ内だけで作り、全体を約160msでフェード後に純正の非アニメ閉鎖を実行する。詳細→通常CCの中間画面を表示しない設計。NoAnimation=trueで即時、DismissDurationで0.05〜0.5秒。診断ログは非同期、/var/mobile/Library/Logs/CCExit.log（最大約64 KiB、ローカルのみ、クラス名と判定のみ）。
- CCExit 0.1.1: 設定アプリ→CCExit（PreferenceLoader）からフェード50〜500ms（標準160ms）、即時閉鎖、タップ・スワイプ、診断を変更できます。変更通知と次回CC表示で再読込。マイホームの空白判定を拡張し、ネストされたネイティブ閉鎖が残った場合は同じフェード中に一度だけ再試行します。DockFit 0.1.0の公開DEBは変更しません。DockFitの任意設定は以下のPreferencesに作成してRespring。
  - /var/mobile/Library/Preferences/com.rufwao.dockfit.plist: Enabled (bool), Manual (bool), PaddingX/Y (number), Width/Height (number), OffsetX/Y (number), ConstrainToScreen, AvoidPageDots (bool), ScreenInset (number)
  - /var/mobile/Library/Preferences/com.rufwao.ccexit.plist: Enabled, TapEnabled, SwipeEnabled, NoAnimation, Diagnostics (bool); FadeMilliseconds (number, milliseconds); legacy DismissDuration (number, seconds)
- 一時的に停止したい場合はChoicyでSpringBoardへの当該Tweak注入を無効化するか、Sileoから当該DEBを削除してRespring。起動が不安定ならDopamineのTweak Injection無効化状態で起動して削除。
- 対応範囲はiOS 16.xのみに限定する。RootHide、iPad、iOS 17以降・他のCC全面改造との互換性は未確認。
- 実機テスト順: DockFit 1段→2段、開閉・アイコンタップ、Atria編集、各サイズ変更。CCExitを単独導入し明るさ・音量・通信詳細・メディア・集中モード、アプリ復帰・ロック画面、通常CCの操作維持を確認。
- ビルド: macOS + Xcode + Theos + ldid + GNU Make + dpkg。双方を各フォルダで gmake package FINALPACKAGE=1 としてビルド。
- ホストロジックテスト: cc -std=c11 -Wall -Wextra -Werror tests/test_logic.c -lm -o /tmp/poc-test && /tmp/poc-test
- No external runtime network or telemetry. Build/packaging tests are not an iPhone runtime test.

# 現在の進捗・検証記録

更新: 2027-01-02。基準はDockFit 0.1.0 / CCExit 0.1.4。

## 公開済みビルド

| 名前 | Package | バージョン | ソースcommit |
|---|---|---|---|
| DockFit | com.rufwao.dockfit | 0.1.0 | 430754b85070cd005cc0aa618f38562138d3bcc9 |
| CCExit | com.rufwao.ccexit | 0.1.4 | 0346f53c6f6f73ef0db87c54216f55e0e59df188 |

DockFit SHA256: `16a4b33c7f5fdb1e75de69bb14aa5298c28ffe69974f0025969061b36e96ff09`
CCExit 0.1.2 SHA256: `d6fdb552a0aa4ad556387ab52fed4b28595a5597bf135c915f2da951ea280fa5`
0.1.2の[ビルド](https://github.com/rufwao/apt-mirror/actions/runs/53289128588)と[公開同期](https://github.com/rufwao/apt-mirror/actions/runs/53289870648)成功。47ホストテスト、公開manifest・Packages・ダウンロードDEBのSHA一致、設定plist同梱、DockFitのハッシュ保持を確認。QuickCC2実機確認は未実施。
0.1.1の[ビルド](https://github.com/rufwao/apt-mirror/actions/runs/53219248077)成功、41個のホスト論理assert、arm64/arm64e、SpringBoard filter、DEBコントロール・設定plistを確認。公開APT manifest・Packages・実ダウンロードのSHA一致を確認。DockFitの実際に配布したDEBは前版とバイト単位で同一。成功したソースcommitはmanifestに記録される。

## 実機による経緯（2027-01-02）
| 版 | DockFit | CCExit |
|---|---|---|
| 0.1.0~poc1 | Atriaの2段ドック背景が追従したが余白が狭い。 | 動作しなかった。 |
| ~poc2 | 余白を20/18ptに増量して改善。下端とページドットの重なりあり。 | 明るさ、音量、通信系で動作。音楽・集中モード・Homeで不足。純正閉鎖は遅かった。 |
| ~poc3 | 下端の枠外突出が解消。Search pillのブラーとの重なりが残った。 | 音楽・集中モード等が改善。非アニメ閉鎖は速過ぎ。Home詳細では独自タップが働かず純正の遅い閉鎖となった。 |
| ~poc4 | Search付近の素材検出が過剰で上部背景が小さくなり、アイコンがはみ出した。 | 一部Home改善。純正アニメ10倍速を試したが速過ぎ、詳細→通常→閉鎖の二段階が見えていた。 |
| 0.1.0 | 上端余白の下限、画面境界、ネイティブ背景の維持で良好な評価。 | 160ms直接フェードがほぼ完璧と評価。マイホームの空白タップのみ一段戻るだけの問題。 |
| 0.1.1 | 0.1.0の配布バイナリをそのまま保持。 | ネイティブ設定画面を追加。Home空白判定と一度の閉鎖再試行を加えたが、マイホームでの問題は実機で再現したまま。現状で受容。 |

設定画面の同梱・キー・既定値はDEB検査で確認済み。実機での設定各項目の保存・即時反映・全CC項目の網羅的な回帰テストは未確認。上表の現物フィードバックを超えた保証はしない。

## 今後の候補（新規依頼があった場合のみ）
- **Home通常画面の直接閉鎖**: 現状は修正保留。断定できる根本原因はない。以下に調査方針を記載。
- DockFitの設定UI（自動/手動、余白、幅・高さ、位置）: 構想のみ、既存plistで指定可。UXは今の自動調整を初期値として保つ。
- 実機で挙動の差異が判明した場合だけ、具体的な再現に基づいて狭く修正する。

## Homeを将来再調査する際の最短ルート
1. 0.1.1にてマイホームの空白タップを1回、Hue accessory詳細の空白タップを1回、純正スライダー操作を1回比較。ログを必要最小限採取する。具体的な部屋名・アクセサリ名・スクリーンショット・生ログは公開リポジトリに置かない。
2. 既存の `tap accepted/rejected ... expanded= ... presented= ... hit= ... outside= ... interactive= ... blank= ... hard= ... homeBlank=...`、`blank tap observed before native gesture`、`direct CC exit fade`、`calling full dismissAnimated:NO`、`presentation state`、`nested dismissal remained visible` を時系列で比較。
3. 受け付けていないなら、タッチ所属window・Home controllerの展開状態・実際のヒット階層が既存の判定に合うかを確認する。受理しているなら、native側の階層遷移と full dismiss 呼出しの順序、state=0/3、トークン・watchdogの挙動を確認する。推測で大量のクラスを無条件許可しない。
4. 以前ログで `HUQuickControlNavigationController` / `HUQuickControlCollectionView` / `HUQuickControlContainerView` がHome詳細で観測された。普通のHome画面は異なる経路の可能性があり、確証なし。 `HUGridServiceCellTextView` は実セルであり閉鎖除外が正しい。過去にはネイティブstate=3が独自pan閾値到達より前に発生した。
5. 修正前に既存の良い挙動、誤操作抑止、フェードと解除処理を回帰確認。ログ不足なら新たな部分的な診断のみを提案する。現行版で許容済みのため自動で追加開発する必要はない。

## CCExit 0.1.2: QuickCC2互換性（実機未確認）
- 2027-01-02: QuickCC2のWi-Fi/Bluetooth一覧で空白タップ・下端スワイプの双方が一段戻るだけと実機報告。
- 公式配布のQuickCC2 2.0.1 rootless DEBのハッシュを照合し、バイナリのクラス名 QC2ListViewController とUIKitのpresentation/dismissal APIを確認。実際のwindow・遷移順は未確認。
- 確認済みクラスのみを識別し、一覧操作を除外した上で短い従来フェードの後に、残存する一覧を非アニメで解除してからCCを閉じる。最大1回の追加呼び出しとwatchdogを設ける。既存設定を維持。
- 実機検証: Wi-Fi/Bluetoothそれぞれ空白タップ・下端スワイプ、項目選択、リストのスクロールと更新、標準CCの再表示。ビルド/公開の成否はActionsとmanifestで確認する。Homeの既知残件には今回触れない。

## 0.1.3 QuickCC2再修正＋診断画面（未実機検証）
0.1.2の実機報告（1/2 20:54 JST）：空白タップはまだ全閉鎖しない。上向きスワイプは閉じるが遅い純正アニメーション。現状の認識が実際のQuickCC2タッチ配送に追随していない可能性があるため、0.1.3では正確なクラスをUIKitのpresent時に記録しSpringBoardのイベント入口とCC windowで観測する。既存のジェスチャーは非QuickCC2のみに維持し、認識したリストの背景・下端に限定、実セル/スクロールを除外。設定から診断ログの表示・更新・共有を可能にする。実座標・Wi-Fi SSID・機器名・画面内容は記録しない。ビルド後、実機で検証する。

0.1.3の[ビルド](https://github.com/rufwao/apt-mirror/actions/runs/53294033134)・[同期](https://github.com/rufwao/apt-mirror/actions/runs/53294680145)成功。60ホスト論理assert、arm64/arm64e・設定bundle/Root.plist・診断画面/共有ボタンの同梱、公開manifest・Packages・実ダウンロードDEB SHA256 `ac5899e7fbaec0179ed05aaeb3201c3afc34ee6a13a8b6e590431da943ce7a71` の一致、DockFitハッシュ維持を確認。ユーザーへ公開を通知済み。実機のQuickCC2操作・PreferenceLoader画面の表示は未確認。

## 0.1.4: 実機ログに基づく背景判定（ユーザー実機確認済み）
2027-01-02、0.1.3の実機ログでQuickCC2のpresent caller=SBBarSwipeAffordanceViewController、list=QC2ListViewController、window=SBControlCenterWindowを確認。背景タップ/スワイプはhit=UIControl、panel=UIView、outside=0、hard=1、scroll=0、dimmer=0、tap=0 pan=0となり、明確に独自の判定で拒否していた。実機ログの生データは非公開。0.1.4はQC2ListViewController内の大きな無関係なアクションを持たないUIControl背景のみを受理。実際のスクロール面・セルは除外。システムジェスチャーwindowのホームバー開始も専用に観測し、キャンセル時も上方向の閾値に達した場合に限り閉じる。既存ログ共有と設定は維持。診断には背景候補のアクション名・分類を追加。

0.1.4の[ビルド／保存](https://github.com/rufwao/apt-mirror/actions/runs/53296164275)成功。67ホスト論理assert。2027-01-02 21:32 JST以降、公開manifest・Packages・実ダウンロードDEBのSHA256 `8d794006e3badd6eb872401cb0f5718ede9842336d9e496f2618036116802473` の一致、iOS rootlessパッケージと診断共有ボタンの同梱、DockFitの従来ハッシュ維持を確認。公開時点ではQuickCC2実機での動作は未確認だった。

**実機結果（2027-01-02 22:03 JST）:** iPhone 13 / iOS 16.1.1 / Dopamine rootless、CCExit 0.1.4に更新した利用者から「完璧に動作した」と報告。直前のQuickCC2 Wi-Fi/Bluetooth一覧の閉鎖不具合に対する受入確認として解決扱いとし、今後の基準版を0.1.4とする。操作別の網羅的なテスト結果や新規ログは未受領であり、Home通常画面の旧残件や全機種の動作を新たに保証するものではない。現行の背景分類・早期入力観測・フェード・設定および共有診断を維持し、追加要望がなければ変更しない。

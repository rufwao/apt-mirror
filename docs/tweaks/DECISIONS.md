# 設計判断と理由

## D1: 2本を分離する
DockとCCのフック対象は別。片方の不具合にもう片方を巻き込みたくない。パッケージID・設定domain・フィルタを分離し、片方のアップデートで他方の公開ファイルを変更しない。SpringBoardのセーフモード等では個別に無効化/削除できる。

## D2: DockFitは既存背景のみ調整、アイコン配置は所有しない
Atriaはすでに2段アイコンを表示し、操作可能だった。問題は純正背景のサイズ不整合だけ。独自の背景View生成、Atriaの配置再実装、アイコンサイズ・ラベル・透明度の変更は過剰で退行を起こしやすい。
- `SBDockView layoutSubviews` の純正後に処理。
- `SBDockIconListView` / `SBIconListView` → 有効な `SBIconView` の `iconImageView` 等のboundsを背景親座標系に変換してunion。
- `DFBackground` は明示的な背景アクセサ/ivarだけを扱い、アイコンリストとは別の実際の背景Viewであることを検証。任意のViewや未知のポインタを変更しない。
- `DFState` に純正frameと最終適用frameを分けて保存。純正が再レイアウトしたときだけ基準を更新し、同じ状態に冪等に適用。不正な範囲や非identity transform、非メインスレッドでは処理しない。
- `DFDotLimit` はページドット・Search pillと近傍の小さな中央寄せ素材を限定走査し、背景上端だけ調整。探索深度・予算を制限。
- 過去の失敗: 単純な20/18pt余白では下端とSearch blurに重なった。広い背景素材を無条件に障害とみなすとアイコンが露出した。そこで `pf_dock_safe_top` で上端をアイコンtop−8ptまでに制限。端の余白は物理的に両立できない場合のみ削る。障害候補なしの複数行では保守的な8ptの上部余白へ寄せる。
- いまの見た目は良好。特定のスクリーンショットに座標をハードコードしない。

## D3: CCExitは階層ごとに二度閉じるのではなく、全体を一度だけ閉じる
最初はジェスチャーで `SBControlCenterController dismissAnimated:completion:` を呼ぶ設計だった。純正アニメを使うと遅く、詳細→通常→閉鎖と中間画面が見えた。非アニメの直接閉鎖は速いが唐突。純正アニメのCALayer速度を10倍にする実験も、各遷移が残る・Homeだけ遅い・表示が速過ぎるため採用しなかった。グローバルなアニメhookも望ましくない。

現行は `CCUIModularControlCenterOverlayViewController` の appearance/layout/state と `SBControlCenterWindow sendEvent:` をhookし、同じwindowに関連づけた `CCExitTarget` を利用する。タッチをnativeへ渡す前に空白/下端ジェスチャーを観測して早期反応。native配信は `%orig` を維持し、既存のUITap/UIPan gesture recognizerは補助。実ボタン/実セル/スクロール等の操作を通常どおり残す。
- expanded view検出とpresentedViewController走査は限定深度、クラス/寸法の裏付けを使用。未知のクラス名を適当に許可しない。
- `CCHardControl` で実操作を除外、`CCInteractive` と `CCDirectBlank` で空白を分類。Home固有の背景は `CCHomeBlank` に限定し、collectionの実セル位置を再確認する。
- close開始時にbusy・tokenで多重閉鎖防止。短時間だけwindowのメモリ内snapshotを載せて全体alphaをフェードし、完了後に `dismissAnimated:NO` を呼ぶ。表示中の中間階層を見せない意図。対応selectorと引数/返り値の型を検査する。state0で復元。watchdog(0.35秒)・tokenでクリーンアップし、元のalphaへ戻す。0.1.1ではまだ表示され、state0/3でない場合に0.10秒後に再試行を一度だけ行う。
- 制約: nativeのHome処理がタッチを別windowで先取りする、あるいはclass/展開判定の差異により、マイホームでなお一段戻るだけになる可能性がある。0.1.1の実機結果は未解決。詳細はSTATUS。推測による原因断定はしない。
- 将来的に完全なnative風の直接アニメが必要なら別設計を検討するが、現在のフェードは好評。閉鎖の開始を遅くすることとアニメ時間を長くすることは別物であり、レスポンスを維持する。

## D4: 設定画面はPreferenceLoaderの宣言plist
フェード微調整の要望。独自のPreferencesバイナリや複雑な設定controllerは不要だった。ネイティブのPSLinkCell/PSSliderCell/PSSwitchCellを使い、フェードをミリ秒で表示する。数値の変更はCFPreferencesとファイルfallbackで読み、Darwin通知と次回appearanceで再読み込み。既存NoAnimationやDismissDuration（秒）と互換。設定項目を追加しても起動時だけのフック有効化とはせず、有効フラグをイベント時に検査する。実機での設定保存/反映全種は未検証。

## D5: QuickCC2の一覧のみ明示的に閉じる (0.1.2)
公開されたQuickCC2 2.0.1のrootless DEBを検査し、QC2ListViewControllerおよびUIKitのmodal APIを確認した。クラス名の推測ではなく、同じCC windowのcontroller階層からこの正確なクラスだけを探す。リスト内のセル・補助ボタン・スクロールは従来通り操作できるようにする。下端スワイプは通常の40pt判定を保持し、QuickCC2のスクロール面では最下端20ptかつ実セルでない場合に限る。標準CCへの段階的な表示遷移を防ぐため既存のフェードを維持した上で、残っているmodalを非アニメで閉じ、その完了後にCC全体を閉じる。native側が先に閉じ始めた場合はtransition coordinatorを利用する。既存のクリーンアップと別に0.45秒のwatchdogを設ける。実機結果が得られるまで互換性は暫定とする。

## D6: QuickCC2のイベント入口と診断 (0.1.3)
0.1.2の実機ではタップが全閉鎖せず、スワイプは遅い。確認済み QC2ListViewController のpresentを追跡し、SpringBoard sendEventで別windowを含むタッチを観測する。CC windowの観測も併用し、同一beginは重複させない。UIKit dimming surfaceと実操作を区別する。既存のCC処理はそのまま。設定は宣言plistから既存PhotoShuffleFixと同形のPreferences bundleへ移行し、同じdomain/key/default/Darwin通知を保つ。ログは設定内に表示し、一時テキストを共有シートに渡す。生ログは公開しない。実機動作は未検証。

## D7: 実機で判明したUIControl背景 (0.1.4)
0.1.3で正確なmodal追跡とログ共有が実際に機能した。QuickCC2の空白がUIControlとして返り、全面UIViewの内側であるため既存のdim判定もoutside判定も通らなかった。汎用hard-controlの除外を全解除せず、QC2ListViewController内の大きなplain UIControl、直接の背景または既知close action、他actionなし、スクロール領域外という条件のみを許可する。system gesture windowからのホームバーの上方向運動も同じ閾値で観測し、正規のタップ・セル・引っ張り更新を尊重する。2027-01-02 22:03 JST、iPhone 13 / iOS 16.1.1 rootlessで0.1.4が完全に動作したとの利用者報告を受け、QuickCC2修正を受入済みとした。0.1.4を回帰確認の基準にする。操作ごとの検証資料は未受領のため全機能・全機種の保証ではない。詳細はSTATUS。

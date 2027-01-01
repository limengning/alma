let storage = new LocalStorage();

/**
 * The home-screen card (2×2): the needs-you count from the paired
 * computer's herdr snapshot and a button that opens Alma on its Agents
 * home. CardSync.updateNeeds pushes fresh data; postCardAction routes in.
 */
@Entry(storage)
@Component
struct AlmaCard {
  @LocalStorageProp('needs') needs: number = 0;
  @LocalStorageProp('label') label: string = 'All caught up';

  build() {
    Column({ space: 6 }) {
      Row() {
        Text('Alma')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#ededf1')
          .layoutWeight(1)
        if (this.needs > 0) {
          Text(String(this.needs))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#1c1c21')
            .backgroundColor('#f4b400')
            .padding({ left: 7, right: 7, top: 1, bottom: 1 })
            .borderRadius(9)
        }
      }
      .width('100%')

      Text(this.label)
        .fontSize(12)
        .fontColor('#a8a8b3')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      Blank()

      Button('Open Alma')
        .fontSize(13)
        .fontColor('#1c1c21')
        .backgroundColor('#ededf1')
        .height(32)
        .borderRadius(12)
        .width('100%')
        .onClick(() => {
          postCardAction(this, {
            action: 'router',
            abilityName: 'EntryAbility',
            params: { page: 'agents' }
          });
        })
    }
    .justifyContent(FlexAlign.SpaceBetween)
    .padding(14)
    .backgroundColor('#26262b')
    .borderRadius(16)
    .width('100%')
    .height('100%')
  }
}

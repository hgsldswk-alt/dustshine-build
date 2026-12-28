import Foundation

struct Preset: Identifiable, Hashable {
    let name: String
    let icon: String
    let cycle: Cycle
    let minutes: Int
    let selected: Bool
    var id: String { name }
    var title: String { L(name) }

    init(_ name: String, _ icon: String, _ cycle: Cycle, _ minutes: Int, _ selected: Bool = false) {
        self.name = name
        self.icon = icon
        self.cycle = cycle
        self.minutes = minutes
        self.selected = selected
    }

    func chore(roomID: UUID, lastDone: Date) -> Chore {
        Chore(roomID: roomID, name: name, icon: icon, cycle: cycle, minutes: minutes, lastDone: lastDone)
    }
}

struct RoomTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let presets: [Preset]
    var title: String { L(name) }

    private static let roomKeys = Set(all.map(\.name))
    private static let choreKeys = Set(all.flatMap(\.presets).map(\.name))

    static func roomTitle(_ name: String) -> String { roomKeys.contains(name) ? L(name) : name }
    static func choreTitle(_ name: String) -> String { choreKeys.contains(name) ? L(name) : name }

    static let all = [
        RoomTemplate(id: "kitchen", name: "厨房", presets: [
            Preset("擦灶台", "flame.fill", .days(7), 5, true),
            Preset("刷水槽", "drop.fill", .daily, 3, true),
            Preset("清洁抽油烟机", "fan.fill", .monthly, 20, true),
            Preset("清理冰箱", "refrigerator.fill", .months(2), 20),
            Preset("消毒砧板", "rectangle.fill", .weekly(3), 3),
            Preset("擦微波炉", "microwave.fill", .weekly(1), 5),
            Preset("清洁烤箱", "oven.fill", .months(3), 25),
            Preset("清理洗碗机滤网", "dishwasher.fill", .weekly(1), 5)
        ]),
        RoomTemplate(id: "bathroom", name: "浴室", presets: [
            Preset("刷浴缸", "bathtub.fill", .days(3), 5, true),
            Preset("清理排水口", "drop.fill", .weekly(1), 5, true),
            Preset("擦镜子", "oval.portrait.fill", .weekly(2), 3, true),
            Preset("刷瓷砖缝", "square.grid.3x3.fill", .monthly, 20),
            Preset("洗浴帘", "curtains.closed", .monthly, 10),
            Preset("除花洒水垢", "shower.fill", .months(2), 10)
        ]),
        RoomTemplate(id: "toilet", name: "厕所", presets: [
            Preset("刷马桶", "toilet.fill", .weekly(3), 5, true),
            Preset("擦马桶盖", "oval.fill", .daily, 2, true),
            Preset("拖厕所地面", "square.grid.2x2.fill", .weekly(2), 5, true),
            Preset("清洁冲洗喷头", "drop.circle.fill", .monthly, 5),
            Preset("擦门把手", "door.left.hand.closed", .weekly(2), 2),
            Preset("洗马桶刷架", "paintbrush.fill", .monthly, 8)
        ]),
        RoomTemplate(id: "living", name: "客厅", presets: [
            Preset("吸尘", "wind", .days(3), 7, true),
            Preset("擦茶几", "table.furniture.fill", .daily, 3, true),
            Preset("打扫沙发", "sofa.fill", .weekly(1), 10, true),
            Preset("清洗空调滤网", "air.conditioner.horizontal.fill", .days(14), 15),
            Preset("擦窗玻璃", "window.vertical.closed", .months(2), 20),
            Preset("擦电视屏幕", "tv.fill", .weekly(1), 4),
            Preset("清洁地毯", "rectangle.split.3x1.fill", .yearly, 40)
        ]),
        RoomTemplate(id: "bedroom", name: "卧室", presets: [
            Preset("换床单", "bed.double.fill", .days(7), 8, true),
            Preset("清扫床底", "bed.double.fill", .weekly(1), 10, true),
            Preset("擦床头柜", "lamp.table.fill", .weekly(2), 3, true),
            Preset("更换枕套", "rectangle.fill", .days(4), 3),
            Preset("晾晒被褥", "sun.max.fill", .days(14), 10),
            Preset("整理衣柜", "cabinet.fill", .months(3), 30)
        ]),
        RoomTemplate(id: "entry", name: "玄关", presets: [
            Preset("扫玄关", "door.left.hand.open", .days(3), 4, true),
            Preset("整理鞋子", "shoe.fill", .daily, 2, true),
            Preset("拍打门垫", "rectangle.fill", .weekly(1), 3, true),
            Preset("擦鞋柜", "cabinet.fill", .monthly, 10),
            Preset("清理伞架", "umbrella.fill", .monthly, 5),
            Preset("擦入户门", "door.left.hand.closed", .days(14), 8)
        ]),
        RoomTemplate(id: "laundry", name: "洗衣区", presets: [
            Preset("清洗洗衣槽", "washer.fill", .monthly, 10, true),
            Preset("清理绒毛滤网", "dryer.fill", .daily, 2, true),
            Preset("擦洗衣机胶圈", "circle.dashed", .weekly(1), 4, true),
            Preset("清洗洗涤剂盒", "tray.fill", .days(14), 5),
            Preset("清扫洗衣机底部", "washer.fill", .months(3), 15),
            Preset("折叠衣物", "tshirt.fill", .daily, 8)
        ]),
        RoomTemplate(id: "balcony", name: "阳台", presets: [
            Preset("扫落叶", "leaf.fill", .weekly(1), 5, true),
            Preset("擦栏杆", "line.3.horizontal", .days(14), 8, true),
            Preset("拖阳台", "square.grid.2x2.fill", .monthly, 10, true),
            Preset("疏通地漏", "drop.fill", .monthly, 8),
            Preset("清洗纱窗", "square.grid.3x3.fill", .months(3), 20),
            Preset("擦晾衣杆", "hanger", .weekly(1), 3)
        ]),
        RoomTemplate(id: "pet", name: "宠物区", presets: [
            Preset("清理猫砂盆", "pawprint.fill", .daily, 4, true),
            Preset("洗食盆", "fork.knife", .daily, 3, true),
            Preset("清理宠物毛发", "pawprint.fill", .weekly(3), 6, true),
            Preset("清洗宠物窝", "house.fill", .days(14), 12),
            Preset("清洁饮水机", "drop.fill", .weekly(1), 6),
            Preset("清洗宠物玩具", "tennisball.fill", .monthly, 10)
        ]),
        RoomTemplate(id: "car", name: "车内", presets: [
            Preset("清理车内垃圾", "trash.fill", .weekly(1), 3, true),
            Preset("车内吸尘", "car.fill", .days(14), 10, true),
            Preset("擦仪表盘", "speedometer", .monthly, 5, true),
            Preset("清洗脚垫", "rectangle.fill", .monthly, 12),
            Preset("擦挡风玻璃", "car.fill", .weekly(1), 5),
            Preset("清理后备箱", "shippingbox.fill", .monthly, 10)
        ])
    ]
}

/// Compile-time flag for building the GitHub Showcase / Screenshot edition:
/// `flutter build apk --release --target-platform android-arm64 --dart-define=RYEYOMI_SHOWCASE=true`
const bool kShowcaseMode =
    bool.fromEnvironment('RYEYOMI_SHOWCASE', defaultValue: false);

const String kShowcaseSourceKey = 'ryeyomi_demo_archive';

/// Pure offline Venera-compatible JS demo source used ONLY when [kShowcaseMode] is true.
const String kShowcaseDemoSourceJs = r'''
class DemoArchiveSource extends ComicSource {
    name = "归档示例馆"
    key = "ryeyomi_demo_archive"
    version = "1.0.0"
    minAppVersion = "1.0.0"
    url = ""

    static _catalog = [
        {
            id: "demo-001",
            title: "纸页与光影",
            subTitle: "林雾 · 连载中",
            cover: "demo://1",
            tags: ["日常", "绘本"],
            description: "在临海旧书店的阁楼里，记录每一本被借阅过的画册与季节流转的故事。",
            part: "编辑精选",
            cat: "日常",
            updateTime: "2026-12-10"
        },
        {
            id: "demo-002",
            title: "暖冬档案馆",
            subTitle: "白川澄 · 完结",
            cover: "demo://2",
            tags: ["日常", "建筑"],
            description: "一座只收藏手绘地图与城市素描的小型纸质档案馆，在雪季迎来新的整理员。",
            part: "编辑精选",
            cat: "建筑",
            updateTime: "2026-12-09"
        },
        {
            id: "demo-003",
            title: "晨雾车站",
            subTitle: "青木遥 · 连载中",
            cover: "demo://3",
            tags: ["日常", "旅行"],
            description: "沿着山间单轨电车逐站下车，描绘清晨五点半的站台、咖啡馆与旅人。",
            part: "编辑精选",
            cat: "日常",
            updateTime: "2026-12-08"
        },
        {
            id: "demo-004",
            title: "星图绘本",
            subTitle: "南野朔 · 连载中",
            cover: "demo://4",
            tags: ["奇幻", "绘本"],
            description: "用铜版画与水彩绘制的虚构星象志，每一话对应一颗只存在于冬夜的星座。",
            part: "编辑精选",
            cat: "奇幻",
            updateTime: "2026-12-07"
        },
        {
            id: "demo-005",
            title: "旧书店物语",
            subTitle: "森本栞 · 完结",
            cover: "demo://5",
            tags: ["日常"],
            description: "神保町风格街角旧书店的日常速写，夹在书页里的车票与便签串起十年光阴。",
            part: "编辑精选",
            cat: "日常",
            updateTime: "2026-12-06"
        },
        {
            id: "demo-006",
            title: "墨水与风",
            subTitle: "浅仓理 · 连载中",
            cover: "demo://6",
            tags: ["奇幻", "绘本"],
            description: "以钢笔线条构建的群岛漂流记，收集不同岛屿的信件与手抄风向志。",
            part: "编辑精选",
            cat: "奇幻",
            updateTime: "2026-12-05"
        },
        {
            id: "demo-007",
            title: "木造回廊",
            subTitle: "高桥弦 · 连载中",
            cover: "demo://7",
            tags: ["建筑"],
            description: "传统木构建筑与现代极简光影的静谧对话，附有结构剖面与手记。",
            part: "新作归档",
            cat: "建筑",
            updateTime: "2026-12-04"
        },
        {
            id: "demo-008",
            title: "雨季来信",
            subTitle: "藤井澪 · 完结",
            cover: "demo://8",
            tags: ["日常", "绘本"],
            description: "梅雨季节里从海边小镇寄往东京的十二封明信片与水彩日记。",
            part: "新作归档",
            cat: "绘本",
            updateTime: "2026-12-03"
        },
        {
            id: "demo-009",
            title: "钟表匠的草图本",
            subTitle: "黑田律 · 连载中",
            cover: "demo://9",
            tags: ["奇幻", "建筑"],
            description: "记录古老天文钟齿轮结构与修复委托的机械幻想短篇集。",
            part: "新作归档",
            cat: "奇幻",
            updateTime: "2026-12-02"
        },
        {
            id: "demo-010",
            title: "植物标本室",
            subTitle: "早川穗 · 连载中",
            cover: "demo://10",
            tags: ["绘本", "日常"],
            description: "按节气整理山野草木的压花与铅笔素描，安静而克制的博物图鉴。",
            part: "新作归档",
            cat: "绘本",
            updateTime: "2026-12-01"
        },
        {
            id: "demo-011",
            title: "灯塔值守日志",
            subTitle: "石井航 · 完结",
            cover: "demo://11",
            tags: ["日常", "建筑"],
            description: "北方岬角灯塔四季值守的寂静生活，海雾、星轨与手冲咖啡。",
            part: "新作归档",
            cat: "建筑",
            updateTime: "2026-11-30"
        },
        {
            id: "demo-012",
            title: "未寄出的画册",
            subTitle: "月见奏 · 连载中",
            cover: "demo://12",
            tags: ["绘本", "奇幻"],
            description: "围绕一本在跳蚤市场被发现的无名素描册展开的温柔寻迹故事。",
            part: "新作归档",
            cat: "绘本",
            updateTime: "2026-11-29"
        }
    ]

    _toComic(item) {
        return new Comic({
            id: item.id,
            title: item.title,
            subTitle: item.subTitle,
            cover: item.cover,
            tags: item.tags,
            description: item.description
        });
    }

    explore = [
        {
            title: "归档示例馆",
            type: "singlePageWithMultiPart",
            load: async () => {
                const featured = DemoArchiveSource._catalog
                    .filter(i => i.part === "编辑精选")
                    .map(i => this._toComic(i));
                const latest = DemoArchiveSource._catalog
                    .filter(i => i.part === "新作归档")
                    .map(i => this._toComic(i));
                return {
                    "编辑精选": featured,
                    "新作归档": latest
                };
            }
        }
    ]

    category = {
        title: "归档示例馆",
        parts: [
            {
                name: "主题分类",
                type: "fixed",
                categories: ["全部", "日常", "奇幻", "建筑", "绘本"],
                itemType: "category"
            }
        ]
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            let list = DemoArchiveSource._catalog.slice();
            if (category && category !== "全部") {
                list = list.filter(i => i.cat === category || (i.tags && i.tags.includes(category)));
            }
            if (options && options[0] === "latest") {
                list.reverse();
            }
            return {
                comics: list.map(i => this._toComic(i)),
                maxPage: 1
            };
        },
        optionList: [
            {
                label: "排序方式",
                options: ["popular-默认推荐", "latest-最新归档"]
            }
        ]
    }

    search = {
        load: async (keyword, options, page) => {
            const q = String(keyword || "").toLowerCase();
            const list = DemoArchiveSource._catalog.filter(i =>
                i.title.toLowerCase().includes(q) ||
                i.subTitle.toLowerCase().includes(q) ||
                i.description.toLowerCase().includes(q)
            );
            return {
                comics: list.map(i => this._toComic(i)),
                maxPage: 1
            };
        },
        optionList: []
    }

    comic = {
        loadInfo: async (id) => {
            const item = DemoArchiveSource._catalog.find(i => i.id === id) || DemoArchiveSource._catalog[0];
            return new ComicDetails({
                title: item.title,
                subTitle: item.subTitle,
                cover: item.cover,
                description: item.description,
                updateTime: item.updateTime,
                tags: {
                    "题材": item.tags,
                    "状态": [item.subTitle.includes("完结") ? "已完结" : "连载中"]
                },
                chapters: {
                    "ep-1": "第 01 话 · 序章",
                    "ep-2": "第 02 话 · 纸页之间",
                    "ep-3": "第 03 话 · 静谧午后",
                    "ep-4": "第 04 话 · 归档手记",
                    "ep-5": "第 05 话 · 尾声"
                }
            });
        },
        loadEp: async (comicId, epId) => {
            const seed = parseInt(String(comicId).replace(/\D/g, ""), 10) || 1;
            const ep = parseInt(String(epId).replace(/\D/g, ""), 10) || 1;
            const base = seed * 10 + ep;
            return {
                images: [
                    `demo://page_${base}_1`,
                    `demo://page_${base}_2`,
                    `demo://page_${base}_3`,
                    `demo://page_${base}_4`,
                    `demo://page_${base}_5`,
                    `demo://page_${base}_6`
                ]
            };
        }
    }
}
''';

# 背单词（learn_english）

一个 Flutter 背单词应用：翻卡 / 选择 / 拼写三种学习模式、SM-2 间隔复习、
每日学习配额、连续朗读、学习统计，内置结构化英语词典。

## 功能

- **学习模式**：翻卡（3D 翻转 + 左右滑动评分）、四选一、拼写
- **复习调度**：SM-2 算法，四档自评（忘了 / 模糊 / 记得 / 简单）
- **悬浮导航栏**：底部胶囊式毛玻璃导航栏，内容从其后滚过
- **统计**：每日背词量、每周趋势、正确率曲线、掌握程度分布
- **朗读**：TTS 连续朗读，后台播放，可切换美式/英式口音
- **备份**：词书/单词/统计导出为 JSON，可导入恢复

## 数据结构

本地 SQLite（移动端 sqflite，桌面端 sqflite_ffi）：

| 表 | 用途 |
|----|------|
| `books` | 词书 |
| `words` | 单词（含 SRS 字段：box / easiness / intervalDays / dueAt 等） |
| `daystats` | 每日学习统计 |
| `dict_json` | 结构化词典（`term` 主键 → `data` 词条 JSON） |

### 内置词典

词典来自 StarDict 格式的《简明英汉词典》（金山词霸 powerword2011），
通过解析脚本转成结构化 JSONL，随应用打包（`assets/dict/dict.jsonl`）。
**首次启动**自动导入 `dict_json` 表，之后查词走索引，毫秒级。

每个词条（JSONL 中一行）：

```json
{
  "term": "abandon",
  "phonetic": "əˈbændən",
  "senses": [
    {"pos": "vt.", "definition": "离弃, 丢弃；遗弃, 抛弃；放弃",
     "examples": [{"en": "例句英文", "cn": "例句中文"}]}
  ],
  "derivatives": [{"term": "abhorrently", "pos": "adv.", "definition": "令人厌恶地"}],
  "extra": [{"tag": "YD", "text": "..."}]
}
```

- `senses`：义项数组，词性（`pos`）、释义（`definition`）、例句（`examples`）分开存放
- `derivatives`：同词条内的派生词（含词性与释义）
- `extra`：冷门标记（YD/DC/CK 等交叉引用）按 `{tag, text}` 结构化留存，便于扩展
- 不保留原始标记文本；查询入口见 `lib/data/dict_json.dart` 的 `StructuredDictionary.lookup`

### 预置词书

首次启动若无词书，自动创建「默认词书」并写入 20 个常用词
（释义/例句从内置词典补全）。词书导入功能入口目前**暂时停用**
（`books_page` / `settings_page` 中相关代码已清理，需要时从 git 历史找回）。

## 词典解析脚本

新词典格式不同时，按同样的输出约定单独写脚本（放 `tools/` 下）：

```bash
# 解析 powerword2011 词典 → assets/dict/dict.jsonl
python tools/parse_powerword.py <解压后的词典目录> assets/dict/dict.jsonl
```

- 只依赖 Python 标准库（gzip / struct / json / re）
- 输出 JSONL 仅为存储介质，应用启动时自动灌入 SQLite
- 换词典：替换 `assets/dict/dict.jsonl`，卸载重装（或清应用数据）后启动即重新导入

## 开发

```bash
flutter pub get
flutter run            # 运行
flutter analyze        # 静态检查
```

## 目录结构

```
lib/
  main.dart              # 入口、主题、底部悬浮导航
  controllers/           # 全局状态与学习会话（SM-2 调度）
  data/
    db.dart              # SQLite 表结构与读写
    dict_json.dart       # 结构化词典模型、查词、预置词书
    models.dart          # Word / Book / DayStat 等模型
    srs.dart             # SM-2 复习算法
  audio/                 # TTS 与连续朗读播放器
  ui/                    # 学习 / 词书 / 统计 / 设置 / 朗读各页
tools/
  parse_powerword.py     # StarDict(powerword) → 结构化 JSONL
assets/dict/
  dict.jsonl             # 内置结构化词典数据
```

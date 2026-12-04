import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shijuan_reader/data/models/reader_settings.dart';
import 'package:shijuan_reader/data/txt/parser.dart';

ParsedNovel _parse(
  String text, {
  String fileName = '测试小说.txt',
  ParagraphReflowMode reflowMode = ParagraphReflowMode.smart,
}) =>
    TxtParser.parse(
      Uint8List.fromList(utf8.encode(text)),
      fileName: fileName,
      reflowMode: reflowMode,
    );

void main() {
  test('splits Chinese chapter headings and extracts metadata', () {
    final parsed = _parse(
      '''
序言内容。

第一章 起点
　　第一段。

第二章 转折
　　第二段。
''',
      fileName: '《测试小说》作者：张三.txt',
    );

    expect(parsed.title, '测试小说');
    expect(parsed.author, '张三');
    expect(parsed.encoding, 'UTF-8');
    expect(parsed.chapters.map((chapter) => chapter.title).toList(), [
      '第一章 起点',
      '第二章 转折',
    ]);
    expect(parsed.content, contains('第一段。'));
    expect(parsed.content, isNot(contains('第一章 起点')));
    expect(parsed.chapters.first.start, 0);
    expect(parsed.chapters.first.end, parsed.chapters.last.start);
  });

  test('supports numbered headings without mistaking body lines', () {
    final parsed = _parse(
      '''
001 一切都那么美好
　　正文一。

002 起猛了
　　正文二。

7点06分，水果玲姐：订了
　　正文三。

003 第三个
　　正文四。

2、陷阱系统，分为防范丧尸和防范人类入侵……
''',
      fileName: '[sxsy.org]末世第一狠人.txt',
    );

    expect(parsed.title, '末世第一狠人');
    expect(parsed.author, isEmpty);
    expect(parsed.chapters, hasLength(3));
    expect(parsed.chapters[0].title, '001 一切都那么美好');
    expect(parsed.chapters[2].title, '003 第三个');
    expect(parsed.content, contains('7点06分'));
    expect(parsed.content, contains('2、陷阱系统'));
  });

  test('splits a long book without headings into sections', () {
    final buffer = StringBuffer();
    for (var i = 0; i < 500; i++) {
      buffer.writeln('　　第$i段，夜色渐深，风从窗缝里钻进来，书页轻轻翻动。');
      buffer.writeln();
    }
    final parsed = _parse(buffer.toString());
    expect(parsed.chapters.length, greaterThan(1));
    expect(parsed.chapters.first.title, '第 1 节');
    expect(parsed.content.length, greaterThan(8000));
  });

  test('joins hard-wrapped lines inside blank-line separated paragraphs', () {
    final parsed = _parse('这是第一行被硬换行\n接着第二行内容\n\n新的段落\n');
    expect(parsed.content, contains('这是第一行被硬换行接着第二行内容'));
    expect(parsed.content, contains('新的段落'));
  });

  test('drops site watermark lines', () {
    final parsed = _parse('第一章 起点\n　　www.sxsy.org\n　　正文。');
    expect(parsed.content, isNot(contains('sxsy.org')));
    expect(parsed.content, contains('正文。'));
  });

  test('keeps a chapter title that ends with a full stop', () {
    final parsed = _parse('''
421 前情
　　正文。

422 请确认收获地址，亲。
　　正文二。

423 后续
　　正文三。
''');
    expect(parsed.chapters.map((chapter) => chapter.title), contains('422 请确认收获地址，亲。'));
  });

  test('supports English chapter headings', () {
    final parsed = _parse('''
Chapter 1 Beginning
Body one.

Chapter 2 Ending
Body two.
''');
    expect(parsed.chapters.map((chapter) => chapter.title).toList(), [
      'Chapter 1 Beginning',
      'Chapter 2 Ending',
    ]);
  });

  test('cleans common file names into titles', () {
    expect(TxtParser.titleFromFileName('[sxsy.org]末世第一狠人.txt'), '末世第一狠人');
    expect(TxtParser.titleFromFileName('《长夜》作者：李四.txt'), '长夜');
    expect(TxtParser.titleFromFileName('无名小说（完本）.txt'), '无名小说');
  });

  test('handles CRLF and empty chapters without crashing', () {
    final parsed = _parse('第一章 只有标题\r\n\r\n第二章 正文\r\n　　内容。\r\n');
    expect(parsed.chapters, hasLength(1));
    expect(parsed.chapters.single.title, '第二章 正文');
    expect(parsed.content, contains('内容。'));
  });

  group('auto paragraph reflow and cleanup', () {
    test('merges comma-broken and mid-sentence indented lines into whole paragraphs', () {
      const messy = '''
第1章 混乱断行
　　当天下午，
　　各大网络平台就同步爆出了官方消息，
　　准备明天全程直播。
　　这是两个本来被硬生生切断的长句，里面蕴含着的某种奇异而深沉的情感
　　深埋在不少人心底，这是无可避免的事情。
　　至少可以保证单元间里面是安全的
　　“真正的考验来了，诸位。”
''';
      final smart = _parse(messy);
      final paras = smart.content.split('\n').where((e) => e.isNotEmpty).toList();
      expect(
        paras[0],
        '　　当天下午，各大网络平台就同步爆出了官方消息，准备明天全程直播。',
      );
      expect(
        paras[1],
        '　　这是两个本来被硬生生切断的长句，里面蕴含着的某种奇异而深沉的情感深埋在不少人心底，这是无可避免的事情。',
      );
      // Omitted-period narration followed by opening speech quote stays separated.
      expect(paras[2], '　　至少可以保证单元间里面是安全的');
      expect(paras[3], '　　“真正的考验来了，诸位。”');
    });

    test('strips HTML tags, dividers, pirate watermarks, and pure comma lines without dropping prose', () {
      const messy = '''
-----------------------------------
本文件来自尚香书苑。
发布页1：sxsy.org
【千寻新免费满文件小说外群：（2月新群）1012283098】
资源来自于网络，仅作学习交流使用，小说资源版权归原作者所有，请购买正版谢谢合作！
====================
测试书名
作者：狐说薪语
第1章 风起
<!——fuckads——>
　　<foncolor=red>
　　，，，
　　他打开手机里的微信群查看最新消息。<－>
　　赵叔恭恭敬敬的问候道。说说520免费小说阅读_www.shuoshuo520.com
------------
''';
      final parsed = _parse(messy);
      expect(parsed.author, '狐说薪语');
      expect(parsed.content, contains('他打开手机里的微信群查看最新消息。'));
      expect(parsed.content, contains('赵叔恭恭敬敬的问候道。'));
      expect(parsed.content, isNot(contains('尚香书苑')));
      expect(parsed.content, isNot(contains('千寻新')));
      expect(parsed.content, isNot(contains('shuoshuo520')));
      expect(parsed.content, isNot(contains('fuckads')));
      expect(parsed.content, isNot(contains('foncolor')));
      expect(parsed.content, isNot(contains('<－>')));
      expect(parsed.content, isNot(contains('------------')));
      expect(parsed.content, isNot(contains('，，，')));
    });

    test('splits oversized wall-of-text paragraphs outside quotation marks', () {
      final sentence =
          '夜风吹过长街，灯火在湿漉漉的青石板上摇曳不停，远处的钟楼敲响了午夜的报时钟声。';
      final wall = List.filled(10, sentence).join();
      final parsed = _parse('第1章 长夜\n　　$wall\n');
      final paras = parsed.content.split('\n').where((e) => e.isNotEmpty).toList();
      expect(paras.length, greaterThanOrEqualTo(2));
      for (final para in paras) {
        expect(para.length, lessThanOrEqualTo(420));
      }
    });

    test('compact mode merges consecutive short narration sentences while keeping quotes separate', () {
      const text = '''
第1章 紧凑测试
　　天亮了。
　　风停了。
　　门推开了。
　　“有人吗？”
　　屋里无人应答。
''';
      final compact = _parse(text, reflowMode: ParagraphReflowMode.compact);
      final paras = compact.content.split('\n').where((e) => e.isNotEmpty).toList();
      expect(paras, hasLength(3));
      expect(paras[0], '　　天亮了。风停了。门推开了。');
      expect(paras[1], '　　“有人吗？”');
      expect(paras[2], '　　屋里无人应答。');
    });
  });

  group('robust chapter detection', () {
    test('handles emoji-prefixed, bracketed, volume-prefixed, and glued headings', () {
      const text = '''
🍎 第1章 初入风车镇
　　第一段内容。

【第2章 夜探酒馆】
　　第二段内容。

第１卷 第3章 节目将终
　　第三段内容。

第4章 大结局

\uFEFF距离诸神黄昏，已是三年光景过去。
''';
      final parsed = _parse(text);
      expect(parsed.chapters, hasLength(4));
      expect(parsed.chapters[0].title, '第1章 初入风车镇');
      expect(parsed.chapters[1].title, '第2章 夜探酒馆');
      expect(parsed.chapters[2].title, '第1卷 第3章 节目将终');
      expect(parsed.chapters[3].title, '第4章 大结局');
      expect(
        parsed.content.substring(parsed.chapters[3].start, parsed.chapters[3].end),
        contains('距离诸神黄昏，已是三年光景过去。'),
      );
    });

    test('recovers missing-space numeric heading inside sequential chapters', () {
      const text = '''
1364 前路危机
　　正文一。

1365一头二臂
　　正文二。

1366 破局而出
　　正文三。
''';
      final parsed = _parse(text);
      expect(parsed.chapters.map((c) => c.title).toList(), [
        '1364 前路危机',
        '1365一头二臂',
        '1366 破局而出',
      ]);
    });

    test('collapses duplicate headings separated by formatting noise and ignores prose false positives', () {
      const text = '''
第1309章 暗号标识

　　<foncolor=red>

　　第1309章暗号标识
　　如果可以将事件理清楚，结局早有端倪。
　　“第一回见到这种阵仗，我心里有点发怵。”
　　第五节车厢里漆黑一片，众人屏住呼吸。

第1310章 暗夜追踪
　　新的篇章。
''';
      final parsed = _parse(text);
      expect(parsed.chapters.map((c) => c.title).toList(), [
        '第1309章 暗号标识',
        '第1310章 暗夜追踪',
      ]);
      final ch1 = parsed.content.substring(parsed.chapters[0].start, parsed.chapters[0].end);
      expect(ch1, contains('第一回见到这种阵仗'));
      expect(ch1, contains('第五节车厢里漆黑一片'));
    });

    test('splits inline and whitespace-glued chapter headings', () {
      const text = '''
第1章 起步　　这是紧跟在章节名后面却丢失了换行符的完整正文内容，总字数足够长以识别为正文段落。
他转身走入夜色之中。第2章 归来 窗外大雨滂沱，檐角滴水不断。
''';
      final parsed = _parse(text);
      expect(parsed.chapters.map((c) => c.title).toList(), [
        '第1章 起步',
        '第2章 归来',
      ]);
      expect(parsed.content, contains('他转身走入夜色之中。'));
      expect(parsed.content, contains('窗外大雨滂沱'));
    });

    test('supports omitted-第 headings such as 01章, 01章 标题, and 【02章】 without false prose hits', () {
      const bareAndTitled = '''
01章
　　第一章正文，窗外细雨蒙蒙。
　　10章以后才精彩，前面主要是铺垫。

02章 初出茅庐
　　第二章正文，剑光掠过屋檐。

【03章 风起云涌】
　　第三章正文，暮色四合。

🍎 04章：破局
　　第四章正文，尘埃落定。
他转身离开。05章 归途 风声猎猎作响，灯火在远处亮起。
''';
      final parsed = _parse(bareAndTitled);
      expect(parsed.chapters.map((c) => c.title).toList(), [
        '01章',
        '02章 初出茅庐',
        '03章 风起云涌',
        '04章：破局',
        '05章 归途',
      ]);
      expect(parsed.content, contains('10章以后才精彩'));

      // Sequential omitted-第 `回` headings and bare sequential `01`/`02`/`03`.
      final seqHui = _parse('''
01回 风起
　　正文一，夜色渐浓，远处灯火点点，故事缓缓拉开帷幕，主角推门走出小院。

02回 雨落
　　正文二，檐下滴水声连成一片，他将长剑收入鞘中，回望山门。

03回 归来
　　正文三，天边泛起微光，漫长的夜色终于散去，新的征程正要开始。
''');
      expect(seqHui.chapters.map((c) => c.title).toList(), [
        '01回 风起',
        '02回 雨落',
        '03回 归来',
      ]);

      final bareNums = _parse('''
01
　　正文一，夜色渐浓，远处灯火点点，风从江南的街巷深处吹来，带起阵阵桂花香气，人们三三两两聚在桥头闲聊。

02
　　正文二，檐下滴水声连成一片，他将长剑缓缓收入鞘中，转身走向长街尽头的那间旧书肆，门前灯笼微微晃动。

03
　　正文三，天边泛起鱼肚白般的微光，漫长的夜色终于渐渐散去，远处传来第一声鸡鸣，新的篇章就此缓缓展开。
''');
      expect(bareNums.chapters.map((c) => c.title).toList(), ['01', '02', '03']);
    });

    test('supports financial capitals and shorthand numerals without prose leaks', () {
      final parsed = _parse('''
文案
　　这是一段简短的作品文案介绍，用来测试扩展序幕类标题的识别能力，确保不会遗漏开头信息。

第壹章 启程
　　清晨薄雾未散，他背起行囊离开山村，踏上通往北方郡城的青石官道。

第廿五章 夜行
　　夜风呼啸而过，树影摇曳不止，众人举着火把穿过幽深峡谷，不敢有丝毫大意。

第卅節 故人重逢
　　茶肆之中灯火微明，多年未见的故友端坐窗前，轻轻推过一盏温热的清茶。

第一集合全部人员准备在黎明前出发，这是命令。

第二部分还需要再仔细核对一遍才行。

间章 暗流
　　远在千里之外的王都暗潮涌动，几封密信在夜幕掩护下悄然送入深宫。

最终章 破晓
　　东方的第一缕晨光照亮城墙，漫长的征途终于在此画上句号，全文终。
正文完
''');
      expect(
        parsed.chapters.map((c) => c.title).toList(),
        [
          '文案',
          '第壹章 启程',
          '第廿五章 夜行',
          '第卅節 故人重逢',
          '间章 暗流',
          '最终章 破晓',
        ],
      );
      String slice(int index) => parsed.content.substring(
            parsed.chapters[index].start,
            parsed.chapters[index].end,
          );
      expect(slice(2), contains('树影摇曳不止'));
      expect(slice(3), contains('第一集合全部人员准备在黎明前出发'));
      expect(slice(3), contains('第二部分还需要再仔细核对一遍才行'));
      expect(slice(5), contains('正文完'));
      expect(
        parsed.chapters.map((c) => c.title),
        isNot(contains('正文完')),
      );
    });

    test('supports hyphenated numbers and parenthesized suffix chapters', () {
      final hyphenated = _parse('''
1-1 序曲
　　清晨的钟声在钟楼上空缓缓回荡，少年推开木门望向远方连绵的山峦，这段路大约走了1-2 分钟。

1-2 交锋
　　石桥两侧箭矢如雨般落下，护卫们迅速结阵抵挡突袭，火光在溪水表面不断闪烁。

1-3 破阵
　　长剑刺破浓雾的一瞬，阵眼处的符石轰然碎裂，伏兵见状纷纷向山林深处退去。
''');
      expect(
        hyphenated.chapters.map((c) => c.title).toList(),
        ['1-1 序曲', '1-2 交锋', '1-3 破阵'],
      );

      final suffixed = _parse('''
初遇（1）
　　细雨蒙蒙的午后，茶馆屋檐下站着一位撑着油纸伞的旅人，正低头拂去衣袖上的水珠。

夜话（2）
　　夜深人静之时，客栈二楼仍亮着一盏微弱油灯，两人隔着木桌低声谈论起旧事。

归途（3）
　　晨风吹散江面雾气，木船缓缓靠岸，岸边古柳随风轻摆，一切又回到最初的起点。
''');
      expect(
        suffixed.chapters.map((c) => c.title).toList(),
        ['初遇（1）', '夜话（2）', '归途（3）'],
      );
    });

    test('supports extended english headings and spelled-out numbers', () {
      final parsed = _parse('''
Prologue
　　The harbor lanterns flickered through the salt mist long before the first merchant ship cleared the breakwater.

Book Two: The Iron Coast
　　Salt winds swept across the cliffs as the watchtowers lit their signal braziers one by one.

Act I
　　Inside the council hall, captains leaned over weathered sea charts while rain hammered against the tall casements.

Interlude
　　Far to the south, a lone courier rode through flooded rice paddies with an unsealed parchment tucked beneath his cloak.

Chapter Twenty
　　At last the storm broke over the eastern cape, revealing the dark silhouettes of the returning fleet.
''');
      expect(
        parsed.chapters.map((c) => c.title).toList(),
        [
          'Prologue',
          'Book Two: The Iron Coast',
          'Act I',
          'Interlude',
          'Chapter Twenty',
        ],
      );
    });

    test('scores dominant numbering style while keeping volume markers', () {
      final parsed = _parse('''
第一卷 風起
　　风起青萍之末，少年扬帆出海，故事自此拉开序幕。

001 启航
　　清晨的码头人声鼎沸，货船缓缓解开缆绳，顺着江水向东驶去，船头旗帜迎风猎猎作响。

002 暗礁
　　入夜后浓雾弥漫江面，第一回，他惨败。那次教训让他时刻盯着水手手里的探竿与火把。

003 转机
　　黎明前风向忽然逆转，经验丰富的老舵手果断下令满帆转向，险之又险地避开了暗流。

004 入港
　　正午时分，远处的灯塔终于出现在视野尽头，甲板上响起水手们疲惫却欢快的呼喊声。
''');
      expect(
        parsed.chapters.map((c) => c.title).toList(),
        ['第一卷 風起', '001 启航', '002 暗礁', '003 转机', '004 入港'],
      );
    });

    test('supports long chapter titles up to 120 chars without prose false positives', () {
      const ch1Title =
          '第1章 关于我在异世界迷宫深处偶遇一位手持巨剑的黑发少女，并且阴差阳错成了她的专属厨师这件事的前半部分记录（测试七十余字至百字）';
      const ch2Title =
          '第十三章 当北风呼啸着掠过荒原尽头的古老城墙与冰封河谷时，远征军终于迎来了决定大陆百年命运的破晓之战（一百零二字以内长标题验证）';
      const ch3Title =
          '014章 黎明之前站在雪峰祭坛顶端望向东方海平面时，终于明白当年先贤留下的那行铭文背后究竟隐藏着怎样的秘密与约定（百字超长章名测试）';

      final cnLong = _parse('''
$ch1Title
　　清晨的风带着炉火余温吹进木屋，案板上刚切好的蔬菜还挂着水珠，一切看上去平静如常。
一开始大家顺着山腰慢慢往前走了很远，直到看见峡谷深处亮起微弱的篝火光影，才终于确认营地方向并没有偏离太多。

【$ch2Title】
　　城头战鼓连响三声，守军迅速列阵，长矛在残月微光下泛起一排冷冽的金属光泽。

$ch3Title
　　雪风卷着云雾散开，朝阳跃出海平线，漫长旅途终于揭开最后一重帷幕。
''');
      expect(
        cnLong.chapters.map((c) => c.title).toList(),
        [ch1Title, ch2Title, ch3Title],
      );

      const eng1 =
          'Chapter 1: The Extraordinary Long Light-Novel Style Opening Subtitle With Nearly Ninety Characters';
      const eng2 =
          'Chapter 2: Across the Endless Frozen Frontier Where Ancient Stone Watchtowers Still Burn Against the Night';
      final engLong = _parse('''
$eng1
　　As dawn broke above the frozen ridge, the signal horns sounded across the valley floor.

$eng2
　　Torchlight flickered along the high parapets while scouts rode through the northern gate.
''');
      expect(
        engLong.chapters.map((c) => c.title).toList(),
        [eng1, eng2],
      );

      const n1 =
          '001 关于我在江南古镇雨夜中偶然买下一本没有署名的旧书，结果发现每一页都能映出过去往事的奇异经历与后续风波';
      const n2 =
          '002 夜半钟声响起之后，茶肆角落那位戴着竹笠的陌生旅人忽然开口讲述起三十年前失踪商队的下落与隐秘线索';
      const n3 =
          '003 晨雾渐渐散去，青石长街尽头出现了一辆没有车夫却缓缓停在老宅门前的漆木马车，车帘背后似乎有人在低声呼唤';

      final numLong = _parse('''
$n1
　　第一段正文叙述窗外绵密细雨打在青瓦檐角，茶水渐渐凉透，灯芯偶尔发出一声轻微爆响。

$n2
　　第二段正文写两人隔桌对坐，老钟表指针指向子夜十二点，廊下风铃忽然无风自动起来。

$n3
　　第三段正文讲述晨光照进深巷石阶，他推开吱呀作响的木门，迎面吹来潮湿却清新的泥土气息。
''');
      expect(
        numLong.chapters.map((c) => c.title).toList(),
        [n1, n2, n3],
      );
    });

    test('supports range headings like 第1章-第10章 and 第1-10章 without false gap splits', () {
      final range1 = _parse('''
第1章-第10章
　　“主播NB，主播666！”
3个人同时涌入直播间刷屏。
第5次挑战副本的记录被刷新了。

第11章-第20章
　　“太强了！我没想到这个游戏居然有人能够通关？！”

第21章-第30章 决战合集
　　夜色深沉，全服玩家齐聚主城广场等待最终倒计时。
''');
      expect(
        range1.chapters.map((c) => c.title).toList(),
        ['第1章-第10章', '第11章-第20章', '第21章-第30章 决战合集'],
      );
      final slice0 = range1.content.substring(
        range1.chapters.first.start,
        range1.chapters.first.end,
      );
      expect(slice0, contains('3个人同时涌入直播间刷屏'));
      expect(slice0, contains('第5次挑战副本的记录被刷新了'));

      final range2 = _parse('''
第1-10章 上卷合集
　　山风穿过古刹残垣，少年的剑锋在夕阳下泛起微光。

第11～20章 中卷合集
　　大雪封山之后，驿站里只剩下一盏如豆油灯。

21-30章 终局篇
　　钟声响彻云海，一切恩怨都在黎明前尘埃落定。
''');
      expect(
        range2.chapters.map((c) => c.title).toList(),
        ['第1-10章 上卷合集', '第11～20章 中卷合集', '21-30章 终局篇'],
      );
    });
  });
}

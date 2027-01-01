# -*- coding: utf-8 -*-
"""老外 bundle 启动页的界面汉化映射。

每条都是启动页原文里的精确片段；`tools/foreign_variant.py adapt_bundle` 按声明次数核对后替换，
上游改了文案或结构就直接报错，避免静默漏翻或错位（见 docs/FOREIGN-SYNC.md「汉化边界」）。

这里只放界面文字：按钮、卡片标题、状态/进度/报错提示、说明段落，以及最新一版 BUILD 更新日志。
`js` / `defaultLua` / `gfx` 是代码，绝不参与替换。
"""

# (启动页英文原文, 中文, 在原始 launcher 中应出现的次数)
LAUNCHER = (
    # ---- 更新日志面板标题行 ----
    (">NEW: '+esc(srv.title)", ">新增： '+esc(srv.title)", 1),

    # ---- 顶栏 / 更新日志面板 ----
    ('<h1>WARZONE MOBILE</h1>', '<h1>使命召唤：战区 手游</h1>', 1),
    ('>SAVE LOG</button>', '>保存日志</button>', 1),
    ('<h2>PATCH NOTES</h2>', '<h2>更新日志</h2>', 1),
    ('>LB / RB SCROLL<', '>LB / RB 翻页<', 1),
    ('>MADE BY TAKERU<', '>作者 TAKERU<', 1),
    ('>BUY ME A COFFEE<', '>请作者喝咖啡<', 1),

    # ---- 附加内容卡片 / 页面 ----
    ('<h2>EXTRAS</h2>', '<h2>附加内容</h2>', 2),
    ('id="e1">OPTIONAL DOWNLOADS<', 'id="e1">可选下载<', 1),
    ('<h3>OPTIONAL DOWNLOADS</h3>', '<h3>可选下载</h3>', 1),
    ('>OPEN</button>', '>打开</button>', 1),
    ('id="exsub">OPTIONAL DOWNLOADS. THE GAME PLAYS WITHOUT THEM.<',
     'id="exsub">可选下载，不装也能正常游戏。<', 1),
    ('<h3>CLASSIC MAPS</h3>', '<h3>经典地图</h3>', 1),
    ('id="omsub">MULTIPLAYER MAPS FROM AN OLDER VERSION OF THE GAME. '
     'YOUR PHONE DOWNLOADS THEM FROM THE GAME\'S SERVERS AND BUILDS THEM FOR THIS VERSION.<',
     'id="omsub">来自游戏旧版本的多人地图。手机会从游戏服务器下载，并按当前版本重新构建。<', 1),
    ('<h2>CONTENT PACKS</h2>', '<h2>内容包</h2>', 1),
    ('<h2>ALL GAME CONTENT</h2>', '<h2>全部游戏内容</h2>', 1),
    ('>DOWNLOAD ALL</button>', '>全部下载</button>', 1),
    ('<h2>MAP DETAIL</h2>', '<h2>地图细节</h2>', 1),
    ('>HIGH-DETAIL MAP DATA, DOWNLOADED IN THE BACKGROUND WHILE YOU PLAY.<',
     '>高精度地图数据，游玩时在后台下载。<', 1),
    ('>ON</button><button id="mdoff">OFF</button>', '>开启</button><button id="mdoff">关闭</button>', 1),
    ('<h3>GRAPHICS DRIVER</h3>', '<h3>图形驱动</h3>', 1),
    ('>FOR EXPERTS. YOUR PHONE\'S OWN DRIVER WORKS FOR MOST PLAYERS. A CUSTOM DRIVER FOR ADRENO GPUS '
     '(FOR EXAMPLE MESA TURNIP, AS A .ZIP FILE) CAN BE FASTER OR FIX PICTURE ERRORS, OR NOT WORK AT ALL. '
     'IF THE GAME DOES NOT START WITH IT, THE NEXT START USES YOUR PHONE\'S DRIVER AGAIN.<',
     '>仅供进阶用户。大多数玩家用手机自带的驱动就够了。给 Adreno GPU 用的自定义驱动（例如打包成 .ZIP 的 '
     'Mesa Turnip）可能更快、能修画面错误，也可能完全无法使用。如果装上后游戏起不来，下次启动会自动改回手机自带的驱动。<', 1),
    ('<h2>ADD A DRIVER</h2>', '<h2>添加驱动</h2>', 1),
    ('>CHOOSE FILE</button>', '>选择文件</button>', 1),
    ('>BACK</button>', '>返回</button>', 1),
    ('>PLAYER NAME<', '>玩家名称<', 1),
    ('>EDIT</button>', '>编辑</button>', 1),
    ('>RESET</button>', '>重置</button>', 1),
    ('id="m1">CHECKING FOR UPDATES...<', 'id="m1">正在检查更新...<', 1),
    ('<h2>GAME CONTENT</h2>', '<h2>游戏内容</h2>', 1),
    ('id="c1">CHECKING THE GAME CONTENT...<', 'id="c1">正在检查游戏内容...<', 1),
    ('<b>PLAY</b>', '<b>开始游戏</b>', 1),
    ('id="ps">PREPARING THE GAME...<', 'id="ps">正在准备游戏...<', 1),

    # ---- 启动页脚本：版本行 / 日志 / 更新卡片 ----
    ("$('ver').textContent='RECOMP MOD  |  BUILD '", "$('ver').textContent='RECOMP MOD  |  构建 '", 1),
    ("'SAVING THE LOG...'", "'正在保存日志...'", 1),
    ("'LOG SAVED: '+String(ls.path||'')", "'日志已保存： '+String(ls.path||'')", 1),
    ("'COULD NOT SAVE THE LOG'", "'无法保存日志'", 1),
    ("title:'BUILD '+u.remote", "title:'构建 '+u.remote", 1),
    ("m1='NOT CHECKED YET'", "m1='尚未检查'", 1),
    ("m1='CHECKING FOR UPDATES...'", "m1='正在检查更新...'", 1),
    ("m1='UP TO DATE';m2='THE NEWEST BUILD IS INSTALLED.'", "m1='已是最新';m2='已安装最新的构建。'", 1),
    ("m1='UPDATE: BUILD '+u.remote", "m1='有更新：构建 '+u.remote", 1),
    ("('DOWNLOAD SIZE '+mb(u.size))", "('下载大小 '+mb(u.size))", 1),
    ("m1='DOWNLOADING BUILD '+u.remote", "m1='正在下载构建 '+u.remote", 1),
    ("m1='BUILD '+u.have+' DOWNLOADED'", "m1='构建 '+u.have+' 已下载'", 1),
    ("u.restart?'THE GAME RESTARTS ITSELF IN '+u.restart+' S.':"
     "'CLOSE AND REOPEN THE GAME TO USE IT.'",
     "u.restart?'游戏将在 '+u.restart+' 秒后自动重启。':"
     "'关闭并重新打开游戏即可使用。'", 1),
    ("m1='UPDATE CHECK FAILED'", "m1='检查更新失败'", 1),

    # ---- 内测通道 ----
    ("m1='BETA: SIGN IN WITH DISCORD';m2='ONLY FOR DISCORD BETA TESTERS'",
     "m1='内测：用 Discord 登录';m2='仅限 Discord 内测成员'", 1),
    ("m1='NOT A BETA TESTER';m2='THIS DISCORD ACCOUNT HAS NO BETA TESTER ROLE'",
     "m1='不是内测成员';m2='这个 Discord 账号没有内测成员身份'", 1),
    ("m1='BETA: ENTER YOUR BETA KEY';m2='THE PERSONAL KEY FROM THE STAFF, THEN SIGN IN WITH DISCORD'",
     "m1='内测：输入内测密钥';m2='填工作人员给你的专属密钥，然后用 Discord 登录'", 1),
    ("m1='BETA SIGN-IN...';m2='ASKING THE BETA SERVER FOR A CODE'",
     "m1='正在登录内测...';m2='正在向内测服务器申请验证码'", 1),
    ("m1='BETA CODE: '+bt.code;m2='CONFIRM IT IN THE BROWSER, OR WITH /BETA LINK IN DISCORD'",
     "m1='内测验证码： '+bt.code;m2='在浏览器里确认，或在 Discord 里用 /BETA 链接确认'", 1),
    ("bt.state=='denied'&&!bch&&(st=='current'||st=='')){m1='NOT A BETA TESTER';m2='BACK ON THE STABLE CHANNEL'",
     "bt.state=='denied'&&!bch&&(st=='current'||st=='')){m1='不是内测成员';m2='已回到稳定版通道'", 1),
    ("+'BETA CHANNEL'", "+'内测通道'", 1),
    ("{download:'DOWNLOAD',check:'CHECK',signin:'SIGN IN',stable:'STABLE',cancel:'CANCEL',key:'SIGN IN'}",
     "{download:'下载',check:'检查',signin:'登录',stable:'稳定版',cancel:'取消',key:'登录'}", 1),
    ("bch?'STABLE':'BETA'", "bch?'稳定版':'内测'", 1),

    # ---- 游戏内容卡片 ----
    ("var c1='CHECKING THE GAME CONTENT...'", "var c1='正在检查游戏内容...'", 1),
    ("{c1='CHECKING THE GAME CONTENT...'", "{c1='正在检查游戏内容...'", 1),
    ("c1='CONTENT ERROR'", "c1='内容出错'", 1),
    ("c1='ON MOBILE DATA: DOWNLOAD '+(tot>0?mb(tot):'THE GAME CONTENT')+'?';"
     "c2='PRESS PLAY TO ANSWER THE GAME (OR CONNECT TO WI-FI)'",
     "c1='移动网络下要下载 '+(tot>0?mb(tot):'游戏内容')+' 吗？';"
     "c2='按「开始游戏」回应游戏（或连上 Wi-Fi）'", 1),
    ("c1='DOWNLOADING '+mb(got)", "c1='正在下载 '+mb(got)", 1),
    ("c1='DOWNLOADING '+mb(p.got)", "c1='正在下载 '+mb(p.got)", 1),
    ("+' PACK(S) IN PROGRESS'", "+' 个内容包下载中'", 2),
    ("+' INSTALLED';c2=(p.missing+p.paused)+' OPTIONAL PACK(S) IN EXTRAS';ca='download'",
     "+' 已安装';c2=(p.missing+p.paused)+' 个可选内容包在「附加内容」里';ca='download'", 1),
    ("c1='ALL CONTENT INSTALLED'", "c1='全部内容已安装'", 1),
    ("+' IN '+p.n+' PACK(S)'", "+'，共 '+p.n+' 个内容包'", 2),
    ("mb(p.free)+' FREE'", "mb(p.free)+' 可用空间'", 2),
    ("ca=='download'?'DOWNLOAD':ca=='pause'?'PAUSE':null", "ca=='download'?'下载':ca=='pause'?'暂停':null", 1),

    # ---- 附加内容：内容包卡片 ----
    ("p1='DOWNLOADING '+mb(p.got)", "p1='正在下载 '+mb(p.got)", 1),
    ("p1=mb(p.got)+' / '+mb(p.tot)+' INSTALLED';p2=(p.missing+p.paused)+' PACK(S) NOT DOWNLOADED'",
     "p1=mb(p.got)+' / '+mb(p.tot)+' 已安装';p2=(p.missing+p.paused)+' 个内容包未下载'", 1),
    ("p1='ALL PACKS INSTALLED'", "p1='全部内容包已安装'", 1),
    ("p1='CHECKED WHEN THE GAME IS READY';p2='THE GAME LOADS BEHIND THIS PAGE'",
     "p1='游戏准备好后再检查';p2='游戏正在这个页面后面加载'", 1),

    # ---- 附加内容：全部游戏内容 ----
    ("a1='STARTS WHEN THE GAME IS READY';a2='THE GAME LOADS BEHIND THIS PAGE'",
     "a1='游戏准备好后开始';a2='游戏正在这个页面后面加载'", 1),
    ("a1='LISTING THE FILES...'", "a1='正在列出文件...'", 1),
    ("a1=(A.state=='paused'?'PAUSED: ':'DOWNLOADING ')", "a1=(A.state=='paused'?'已暂停： ':'正在下载 ')", 1),
    ("(A.wait?'NO CONNECTION, WAITING  |  ':'')", "(A.wait?'无网络连接，等待中  |  ':'')", 1),
    ("+A.n+' FILES'+(A.failed?'  |  '+A.failed+' FAILED':'')", "+A.n+' 个文件'+(A.failed?'  |  '+A.failed+' 个失败':'')", 1),
    ("(A.state=='running'?'  |  KEEPS GOING AFTER PLAY':'')", "(A.state=='running'?'  |  进入游戏后继续下载':'')", 1),
    ("a1='NEW: CHARMS FOR OFFLINE PLAY';a2='+'+mb(A.more)+"
     "'  |  CAMOS, LARGE DECALS AND STICKERS ARE HERE ALREADY'",
     "a1='新增：离线可用的挂件';a2='+'+mb(A.more)+"
     "'  |  迷彩、大贴花和挂饰已经装好了'", 1),
    ("A.failed+' FILES COULD NOT BE DOWNLOADED':'ALL CONTENT IS ON THIS PHONE'",
     "A.failed+' 个文件下载失败':'全部内容已在本机'", 1),
    ("mb(A.total)+' DETAIL, ALSO WITHOUT INTERNET'+(A.skins?'  |  WITH SKINS':'  |  SKINS: +15 GB')",
     "mb(A.total)+' 高精度数据，断网也能用'+(A.skins?'  |  含皮肤':'  |  皮肤：+15 GB')", 1),
    ("a1='DOWNLOAD STOPPED'", "a1='下载已停止'", 1),
    ("a1='EVERY MAP IN FULL DETAIL, ALSO OFFLINE';a2='WITH CAMOS, CHARMS, DECALS, STICKERS. "
     "EVERYTHING: ALSO EVERY OPERATOR AND WEAPON SKIN'",
     "a1='所有地图完整精度，断网也能玩';a2='包含迷彩、挂件、贴花和挂饰；完整内容还包括所有干员和武器皮肤'", 1),
    ("setBtn($('abtn'),aa=='pause'?'PAUSE':aa=='start'?(A.state=='paused'?'RESUME':'MAPS: 6 GB'):"
     "aa=='retry'?'RETRY':aa=='check'?'CHECK':aa=='skins'?'ADD SKINS':aa=='more'?'DOWNLOAD':null",
     "setBtn($('abtn'),aa=='pause'?'暂停':aa=='start'?(A.state=='paused'?'继续':'地图包：6 GB'):"
     "aa=='retry'?'重试':aa=='check'?'检查':aa=='skins'?'加上皮肤':aa=='more'?'下载':null", 1),
    ("'EVERYTHING: 21 GB'", "'全部内容：21 GB'", 1),

    # ---- 玩家名称 ----
    ("el.placeholder='NOT SET (GAME DEFAULT)'", "el.placeholder='未设置（用游戏默认名）'", 1),
    ("'THE GAME\\'S NAME')+' IS USED FROM THE NEXT START OF THE GAME'",
     "'游戏默认名')+' 从下次启动游戏起生效'", 1),
    ("'SHOWN IN LOBBIES, THE SCOREBOARD AND THE GAME LIST. CHANGES APPLY AT THE NEXT START.'",
     "'显示在大厅、记分板和游戏列表里；改动从下次启动游戏起生效。'", 1),
    ("?'SAVE':'EDIT'", "?'保存':'编辑'", 1),
    ("'SAVED. USED FROM THE NEXT START OF THE GAME.'", "'已保存，从下次启动游戏起生效。'", 1),
    ("'RESET. THE GAME\\'S NAME IS USED FROM THE NEXT START.'", "'已重置，从下次启动游戏起改用游戏默认名。'", 1),

    # ---- 主页面附加内容摘要 ----
    ("'CLASSIC MAPS '+en+' / '+ea+(eu?', '+eu+' UPDATE'+(eu>1?'S':''):'')",
     "'经典地图 '+en+' / '+ea+(eu?', '+eu+' 个更新':'')", 1),
    ("ex.push('PACKS DOWNLOADING')", "ex.push('内容包下载中')", 1),
    ("(p.missing+p.paused)+' CONTENT PACK(S)'", "(p.missing+p.paused)+' 个内容包'", 1),
    ("'NEW CONTENT: '+mb(A.more)", "'新内容： '+mb(A.more)", 1),
    ("'ALL CONTENT ON THE PHONE'", "'全部内容已在本机'", 1),
    ("'ALL CONTENT '+Math.floor(100*A.have/A.total)+'%'", "'全部内容 '+Math.floor(100*A.have/A.total)+'%'", 1),
    (":'ALL GAME CONTENT')", ":'全部游戏内容')", 1),
    ("ex.push('MAP DETAIL '+(md?'ON':'OFF'))", "ex.push('地图细节 '+(md?'开启':'关闭'))", 1),
    ("'CUSTOM GRAPHICS DRIVER FAILED'", "'自定义图形驱动失败'", 1),
    ("'CUSTOM GRAPHICS DRIVER')", "'自定义图形驱动')", 1),

    # ---- PLAY 按钮副标题 ----
    ("$('ps').textContent=closed?'STARTING...':want?"
     "'FINISHING THE CONTENT INSTALL, THE GAME STARTS BY ITSELF':ready?'OFFLINE  |  RECOMP MOD':"
     "cellAsk()?'THE GAME ASKS ABOUT MOBILE DATA: PRESS PLAY':T.CDNIPromptName?"
     "'THE GAME ASKS SOMETHING: PRESS PLAY':handover()?'PRESS PLAY TO CONTINUE THE INSTALL':"
     "'PREPARING THE GAME...'",
     "$('ps').textContent=closed?'正在启动...':want?"
     "'正在完成内容安装，游戏会自动开始':ready?'离线  |  RECOMP MOD':"
     "cellAsk()?'游戏在问是否用移动数据：请按「开始游戏」':T.CDNIPromptName?"
     "'游戏有提示：请按「开始游戏」':handover()?'按「开始游戏」继续安装':"
     "'正在准备游戏...'", 1),

    # ---- 经典地图卡片 ----
    ("'NEEDS '+mb(m.need)+' FREE WHILE IT BUILDS, YOU HAVE '+mb(fr)",
     "'构建期间需要 '+mb(m.need)+' 可用空间，当前可用 '+mb(fr)", 1),
    ("b=m.update?'UPDATE':'INSTALL'", "b=m.update?'更新':'安装'", 1),
    ("{t:'GETTING THE RECIPE...',p:0}", "{t:'正在获取配方...',p:0}", 1),
    ("{t:'DOWNLOADING AND BUILDING '+m.pct+'%'+(m.wait?'  |  NO CONNECTION, WAITING':''),p:m.pct/100}",
     "{t:'正在下载并构建 '+m.pct+'%'+(m.wait?'  |  无网络连接，等待中':''),p:m.pct/100}", 1),
    ("return {t:'FAILED: '+L.err,b:b,r:m.update}", "return {t:'失败： '+L.err,b:b,r:m.update}", 1),
    ("{t:rs?'REMOVED. THE GAME RESTARTS ITSELF IN '+rs+' S.':"
     "(k?'REMOVED.':'REMOVED. GONE FROM THE MAP LIST AFTER A RESTART.'),b:'INSTALL'}",
     "{t:rs?'已移除。游戏将在 '+rs+' 秒后自动重启。':"
     "(k?'已移除。':'已移除，重启游戏后从地图列表消失。'),b:'安装'}", 1),
    ("{t:'UPDATE AVAILABLE  |  '+(low||'DOWNLOAD '+mb(m.dl)+'  |  NEEDS '+mb(m.need)+' FREE'),b:b,r:true,ok:1}",
     "{t:'有更新可用  |  '+(low||'下载 '+mb(m.dl)+'  |  需要 '+mb(m.need)+' 可用空间'),b:b,r:true,ok:1}", 1),
    ("{t:k==1?'INSTALLED. USED WITH RULES > MOVEMENT RULE SET > OMNIMOVEMENT.':"
     "rs?'INSTALLED. THE GAME RESTARTS ITSELF IN '+rs+' S.':"
     "k==2?'INSTALLED. ON / OFF IN THE GAME: ADVANCED GRAPHICS > DISPLAY.':"
     "m.active?'INSTALLED. IN THE MULTIPLAYER MAP LIST.':"
     "'INSTALLED. IN THE MULTIPLAYER MAP LIST AFTER A RESTART OF THE GAME.',b:'REMOVE',ok:1}",
     "{t:k==1?'已安装，在「规则 > 移动规则集 > 全方位移动」里启用。':"
     "rs?'已安装。游戏将在 '+rs+' 秒后自动重启。':"
     "k==2?'已安装，在游戏里「高级画面 > 显示」中开关。':"
     "m.active?'已安装，已在多人地图列表里。':"
     "'已安装，重启游戏后出现在多人地图列表里。',b:'移除',ok:1}", 1),
    ("{t:low||'DOWNLOAD '+mb(m.dl)+'  |  USES '+mb(m.size)+'  |  NEEDS '+mb(m.need)+' FREE WHILE IT BUILDS',"
     "b:'INSTALL'}",
     "{t:low||'下载 '+mb(m.dl)+'  |  占用 '+mb(m.size)+'  |  构建期间需要 '+mb(m.need)+' 可用空间',"
     "b:'安装'}", 1),
    ("a='LOADING THE MAP LIST...'", "a='正在载入地图列表...'", 1),
    ("a='COULD NOT LOAD THE MAP LIST'", "a='无法载入地图列表'", 1),
    ("a=n+' OF '+ms.length+' INSTALLED'", "a='已安装 '+n+' / '+ms.length", 1),
    ("o.err&&!ms.length?'RETRY':null", "o.err&&!ms.length?'重试':null", 1),
    ("'MAPS AND WEAPONS FROM OTHER VERSIONS OF THE GAME.'",
     "'来自游戏其它版本的地图和武器。'", 1),
    ("'MULTIPLAYER MAPS FROM AN OLDER VERSION OF THE GAME.'",
     "'来自游戏旧版本的多人地图。'", 1),
    ("' YOUR PHONE DOWNLOADS THEM FROM THE GAME\\'S SERVERS AND BUILDS THEM FOR THIS VERSION.'",
     "' 手机会从游戏服务器下载，并按当前版本重新构建。'", 1),
    ("(o.free>0?'  '+mb(o.free)+' FREE.':'')", "(o.free>0?'  可用空间 '+mb(o.free)+'。':'')", 1),
    ("?'REMOVE':null", "?'移除':null", 2),
    ("x.b!='REMOVE'", "x.b!='移除'", 1),

    # ---- 图形驱动卡片 ----
    ("'THE GAME DID NOT START'", "'游戏没有启动'", 1),
    ("'FILES MISSING'", "'文件缺失'", 1),
    ("'IT IS NOT FOR YOUR PHONE\\'S GPU'", "'它不适用于你手机的 GPU'", 1),
    ("'YOUR PHONE CANNOT LOAD IT'", "'你的手机加载不了它'", 1),
    ("'NOT POSSIBLE ON THIS PHONE'", "'这台手机不支持'", 1),
    ("'CHOOSE THE DRIVER FILE...'", "'正在选择驱动文件...'", 1),
    ("'INSTALLING...'", "'正在安装...'", 1),
    ("rs?'THE GAME RESTARTS IN '+rs+' S':g.msg", "rs?'游戏将在 '+rs+' 秒后重启':g.msg", 1),
    ("g.bad.name+' DID NOT WORK'+' ('+gdWhy(g.bad.why)+')'+'. YOUR PHONE\\'S DRIVER IS IN USE.'",
     "g.bad.name+' 没有生效'+'（'+gdWhy(g.bad.why)+'）'+'。已改回手机自带的驱动。'", 1),
    ("'THE GAME STOPPED WITH A GRAPHICS ERROR ON '+g.lost+'. IF THAT HAPPENS AGAIN, USE YOUR PHONE\\'S DRIVER.'",
     "'游戏在 '+g.lost+' 上因图形错误退出。如果再次发生，请改用手机自带的驱动。'", 1),
    ("'A DRIVER PACKAGE (.ZIP) FOR YOUR PHONE\\'S ADRENO GPU.'",
     "'适用于你手机 Adreno GPU 的驱动包（.ZIP）。'", 1),
    ("bz?null:'CHOOSE FILE'", "bz?null:'选择文件'", 1),
    ("{id:'',name:'YOUR PHONE\\'S DRIVER',info:'STANDARD'}", "{id:'',name:'手机自带驱动',info:'标准'}", 1),
    ("(d.id==g.used?'IN USE':d.id==g.active?'USED FROM THE NEXT START':'')",
     "(d.id==g.used?'使用中':d.id==g.active?'下次启动后生效':'')", 1),
    ("bz?null:'USE',true", "bz?null:'使用',true", 1),

)

# 最新一版 BUILD 更新日志（bundle['notes'] 的第一段）；键是整行原文，值是整行中文。
NOTES_NEWEST = {
    '# BUILD 2026-12-31': '# 构建 2026-12-31',
    '- NEW: FIREWORKS OVER SHIPMENT AROUND NEW YEAR, ON 31 DECEMBER AND 1 JANUARY. '
    'YOU CAN SWITCH THEM IN GRAPHICS > FIREWORKS.':
        '- 新增：跨年期间（12 月 31 日和 1 月 1 日）SHIPMENT 上空会放烟花，可在「画面 > 烟花」里开关。',
    '- FIXED: THE GAME COULD STOP WHEN YOU LEFT A BIG MAP OR WENT ON TO THE NEXT ONE.':
        '- 修复：离开大地图或接着进入下一张地图时，游戏可能卡死。',
    '- FIXED: THE GAME COULD CLOSE AFTER A CLASS CHANGE IN A MATCH, OR WHEN THE DISPLAY WAS BUILT ANEW.':
        '- 修复：对局中换配装、或显示画面重建后，游戏可能闪退。',
    '- FIXED: AFTER MANY MENU PAGES AND MATCHES THE MENUS COULD RUN OUT OF MEMORY.':
        '- 修复：打开大量菜单页、打过很多局之后，菜单可能内存耗尽。',
    '- FIXED: BUY STATIONS CAN BE USED WITH A CONTROLLER. B CLOSES THEM AND THEY OPEN AGAIN RIGHT AWAY.':
        '- 修复：购买站可以用手柄操作；按 B 关掉后会立刻重新打开。',
    '- FIXED: PLAY NOW SAYS WHY A MATCH DOES NOT START, AND HOST, JOIN AND START MATCH WAIT UNTIL '
    'THE MAIN MENU IS READY.':
        '- 修复：「立即游玩」现在会说明对局为什么没开始；建房、加入和开始对局会等主菜单就绪后再执行。',
    '- FIXED: A PLAYER WHOSE NETWORK CHANGES IN THE MIDDLE OF AN ONLINE GAME STAYS CONNECTED.':
        '- 修复：联机对局中途换了网络的玩家会保持连接。',
    '- FIXED: A GAME PICKED IN THE INTERNET LIST COULD CONNECT YOU TO ANOTHER HOST.':
        '- 修复：从联机列表里选的对局，可能把你连到别的主机。',
    '- FIXED: SURVIVAL WITH FRIENDS: GUESTS GET THE HOST\'S TEAM.':
        '- 修复：和好友玩生存模式时，客人会进入房主所在的队伍。',
    '- FIXED: THE FIRST MATCH OF A HOSTED LOBBY HAS THE BOTS OF ITS MODE.':
        '- 修复：自己建的大厅，首局会带上该模式的机器人。',
    '- FIXED: AMMO IN THE DMZ BACKPACK CAN BE USED AGAIN.':
        '- 修复：DMZ 背包里的弹药可以正常使用了。',
    '- FIXED: WHITE BOXES WHERE A MAP OR WEAPON PICTURE WAS NOT LOADED YET.':
        '- 修复：地图或武器图片还没加载出来时显示白块的问题。',
    '- FIXED: THE OPENING TEXT, THE SCOREBOARD AND THE LOADING SCREEN SHOW THE RIGHT MAP NAME.':
        '- 修复：开场文字、记分板和载入界面会显示正确的地图名。',
    '- FIXED: TAP TO SEE TEAM SCORES AFTER A MATCH SHOWED AN EMPTY PAGE.':
        '- 修复：对局结束后点开队伍比分，页面是空的。',
    '- FIXED: SHOOT HOUSE NO LONGER OFFERS HEADQUARTERS, BECAUSE THAT MATCH NEVER FINISHED LOADING.':
        '- 修复：SHOOT HOUSE 不再提供「司令部」模式，那个对局一直加载不完。',
    '- FIXED: THE BLACK OPS 6 SNIPERS WALK AND SPRINT WITH THEIR OWN ANIMATIONS.':
        '- 修复：黑色行动 6 的狙击枪走路和冲刺会用自己的动作。',
    '- FIXED: WRONG COLOURS FOR A WHOLE MATCH ON THE GALAXY S25 ULTRA. (ANDROID)':
        '- 修复：Galaxy S25 Ultra 上整局颜色错误。（安卓）',
    '- FIXED: COMING BACK TO THE APP AFTER A WHILE NO LONGER ENDS THE MATCH. (ANDROID)':
        '- 修复：离开一会儿再回到应用，对局不会再被结束。（安卓）',
    '- FIXED: GREY GROUND AND WALLS ON THE CLASSIC MAPS. (ANDROID)':
        '- 修复：经典地图上地面和墙壁发灰。（安卓）',
    '- FIXED: A FAST MOUSE LOST MOST OF ITS MOVEMENT, AND ESCAPE, THE ARROW KEYS AND ENTER WORK IN '
    'THE PAUSE MENU. (ANDROID)':
        '- 修复：鼠标快速移动时大部分位移丢失；暂停菜单里的 Esc、方向键和回车可用。（安卓）',
    '- FIXED: THE BACK BUTTON OF THE PHONE WORKS ON THE GAME\'S OWN PAGES. (ANDROID)':
        '- 修复：手机返回键在游戏自带页面上可用。（安卓）',
}

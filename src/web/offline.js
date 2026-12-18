/* lab: 断网启动的过渡页（本项目替换，2026-12-14）。
 *
 * 原 d23 版本做三件事：藏掉「你处于离线状态」遮罩；补发 fence；3 秒后跳到进度页。
 * 这里保留「藏遮罩」和「跳进度页」，**删掉提前补发的 passPreloginFence**：
 * 我们自己的 index.html（v52/v55 注释）已经确认，校验没完成就提前放行，引擎会转去做
 * 自己的更新检查，卡在「正在连接更新服务器」，表现就是永远进不去。fence 现在只有一个
 * 来源：index.html 在 isCDNIFinished 为真之后发的那一次（以及玩家亲手点开始）。
 */
function labPost(n) { try { jsBridge.post(n); } catch (e) {} }
function labHide() {
  var b = document.getElementById('offline');
  if (b) b.style.display = 'none';
}
document.addEventListener('DOMContentLoaded', labHide);
labHide();
if (window.navigator.onLine === false) {
  setTimeout(function () { labPost('sysReady'); }, 600);
  setTimeout(function () { try { location.replace('index.html'); } catch (e) {} }, 3000);
}

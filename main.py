import os, json, threading, subprocess, yt_dlp
import flet as ft
import flet_audio as fta

FAV_FILE = "/storage/emulated/0/yt_glass_favs.json"
COOKIE_FILE = "/storage/emulated/0/yt_cookies.txt"

def load_favs():
    if os.path.exists(FAV_FILE):
        try:
            with open(FAV_FILE, "r", encoding="utf-8") as f:
                return json.load(f)
        except Exception:
            pass
    return []

def save_favs(favs):
    try:
        with open(FAV_FILE, "w", encoding="utf-8") as f:
            json.dump(favs, f, ensure_ascii=False, indent=2)
    except Exception:
        pass

def main(page: ft.Page):
    page.title = "Liquid Glass Music"
    page.theme_mode = ft.ThemeMode.DARK
    page.padding = 0

    audio = fta.Audio(autoplay=False, volume=1.0)
    page.services.append(audio)

    st = {
        "tab": 0, "full": False, "playing": False, "has_src": False, "dur": 1, "pos": 0,
        "queue": [], "idx": -1, "cur": None, "favs": load_favs(),
        "blur": 18, "op": 0.12, "acc": "#FF2D55",
        "bg": ["#0B0F19", "#2A0E24", "#0D1B2A"],
    }

    def glass(content, r=22, p=14, h=None, w=None, click=None):
        return ft.Container(
            content=content, border_radius=r, padding=p, height=h, width=w, on_click=click,
            bgcolor=ft.Colors.with_opacity(st["op"], "#FFFFFF"),
            border=ft.Border.all(1, ft.Colors.with_opacity(0.24, "#FFFFFF")),
            blur=ft.Blur(st["blur"], st["blur"], ft.BlurTileMode.CLAMP),
        )

    def thumb_url(vid):
        return __import__("base64").b64decode("aHR0cHM6Ly9pLnl0aW1nLmNvbS92aS8=").decode() + str(vid) + "/hqdefault.jpg" if vid else ""

    def watch_url(vid):
        return __import__("base64").b64decode("aHR0cHM6Ly93d3cueW91dHViZS5jb20vd2F0Y2g/dj0=").decode() + str(vid)

    def fmt_ms(ms):
        s = max(0, int(ms // 1000))
        return f"{s // 60}:{s % 60:02d}"
    m_cov = ft.Image(src="", width=44, height=44, border_radius=10, fit="cover", visible=False)
    m_tit = ft.Text("Ничего не играет", size=14, weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS)
    m_sub = ft.Text("Запустите Мою волну или найдите трек", size=11, color=ft.Colors.WHITE_70, max_lines=1)
    m_play = ft.IconButton(ft.Icons.PLAY_ARROW_ROUNDED, icon_size=30, icon_color="#FFFFFF")
    m_like = ft.IconButton(ft.Icons.FAVORITE_BORDER_ROUNDED, icon_size=22, icon_color="#FFFFFF")
    m_prog = ft.ProgressBar(value=0, height=2, color=st["acc"], bgcolor=ft.Colors.WHITE_24)

    f_cov = ft.Image(src="", width=290, height=290, border_radius=24, fit="cover")
    f_tit = ft.Text("Выберите трек", size=22, weight=ft.FontWeight.BOLD, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS)
    f_art = ft.Text("YouTube Music", size=15, color=ft.Colors.WHITE_70, max_lines=1)
    f_tcur = ft.Text("0:00", size=12, color=ft.Colors.WHITE_70)
    f_ttot = ft.Text("0:00", size=12, color=ft.Colors.WHITE_70)
    f_slid = ft.Slider(min=0, max=100, value=0, active_color="#FFFFFF", inactive_color=ft.Colors.WHITE_24, on_change_end=lambda e: audio.seek(int(e.control.value)) if st["has_src"] else None)
    f_play = ft.IconButton(ft.Icons.PLAY_ARROW_ROUNDED, icon_size=42, icon_color="#000000")
    f_like = ft.IconButton(ft.Icons.FAVORITE_BORDER_ROUNDED, icon_size=28, icon_color="#FFFFFF")

    def upd_like():
        c = st["cur"]
        liked = c and any(x["id"] == c["id"] for x in st["favs"])
        ico = ft.Icons.FAVORITE_ROUNDED if liked else ft.Icons.FAVORITE_BORDER_ROUNDED
        col = st["acc"] if liked else "#FFFFFF"
        m_like.icon, m_like.icon_color = ico, col
        f_like.icon, f_like.icon_color = ico, col

    def toggle_like(e):
        c = st["cur"]
        if not c:
            return
        if any(x["id"] == c["id"] for x in st["favs"]):
            st["favs"] = [x for x in st["favs"] if x["id"] != c["id"]]
        else:
            st["favs"].insert(0, c)
        save_favs(st["favs"])
        upd_like()
        render()

    m_like.on_click = toggle_like
    f_like.on_click = toggle_like

    def toggle_play(e):
        if not st["has_src"]:
            start_wave(None)
            return
        if st["playing"]:
            audio.pause()
            st["playing"] = False
            m_play.icon = ft.Icons.PLAY_ARROW_ROUNDED
            f_play.icon = ft.Icons.PLAY_ARROW_ROUNDED
        else:
            audio.resume()
            st["playing"] = True
            m_play.icon = ft.Icons.PAUSE_ROUNDED
            f_play.icon = ft.Icons.PAUSE_ROUNDED
        page.update()

    m_play.on_click = toggle_play
    f_play.on_click = toggle_play
    def on_pos(e):
        p = int(e.data)
        st["pos"] = p
        if st["dur"] > 0 and p <= st["dur"]:
            m_prog.value = p / st["dur"]
            f_slid.value = p
            f_tcur.value = fmt_ms(p)
            page.update()

    def on_dur(e):
        d = int(e.data)
        if d > 0:
            st["dur"] = d
            f_slid.max = d
            f_ttot.value = fmt_ms(d)
            page.update()

    audio.on_position_changed = on_pos
    audio.on_duration_changed = on_dur

    def play_item(item, q=None, idx=0):
        if q is not None:
            st["queue"], st["idx"] = q, idx
        st["cur"] = item
        m_tit.value, f_tit.value = item["title"], item["title"]
        m_sub.value, f_art.value = "Загрузка потока...", item["artist"]
        if item.get("thumb"):
            m_cov.src, f_cov.src = item["thumb"], item["thumb"]
            m_cov.visible = True
        upd_like()
        page.update()

        def work():
            try:
                cache_dir = "/storage/emulated/0/yt_glass_cache"
                os.makedirs(cache_dir, exist_ok=True)
                out_tpl = os.path.join(cache_dir, f"{item['id']}.%(ext)s")
                existing = [os.path.join(cache_dir, f) for f in os.listdir(cache_dir) if f.startswith(item['id'] + ".")]
                if existing:
                    local_file = existing[0]
                else:
                    opts = {
                        "format": "bestaudio[ext=m4a]/bestaudio/best",
                        "outtmpl": out_tpl,
                        "quiet": True,
                        "noplaylist": True,
                        "nocheckcertificate": True,
                        "extractor_args": {"youtube": {"player_client": ["android", "web"]}},
                    }
                    if os.path.exists(COOKIE_FILE):
                        opts["cookiefile"] = COOKIE_FILE
                    with yt_dlp.YoutubeDL(opts) as ydl:
                        info = ydl.extract_info(item["url"], download=True)
                        local_file = ydl.prepare_filename(info)
                audio.src = local_file
                st["has_src"], st["playing"] = True, True
                m_play.icon = ft.Icons.PAUSE_ROUNDED
                f_play.icon = ft.Icons.PAUSE_ROUNDED
                m_sub.value = item["artist"]
                page.update()
                audio.play()
            except Exception as ex:
                m_sub.value = f"Ошибка: {str(ex)[:35]}"
                page.update()

        threading.Thread(target=work, daemon=True).start()

    def next_track(e=None):
        if st["queue"] and st["idx"] + 1 < len(st["queue"]):
            play_item(st["queue"][st["idx"] + 1], st["queue"], st["idx"] + 1)

    def prev_track(e=None):
        if st["queue"] and st["idx"] - 1 >= 0:
            play_item(st["queue"][st["idx"] - 1], st["queue"], st["idx"] - 1)

    res_col = ft.Column(spacing=8)
    wave_st = ft.Text("Бесконечный поток под ваш вкус", size=13, color=ft.Colors.WHITE_70)

    def fetch_yt(query, limit=12, auto=False):
        if not query:
            return
        wave_st.value = "Подбираю треки..."
        page.update()

        def work():
            try:
                opts = {"extract_flat": True, "quiet": True}
                if os.path.exists(COOKIE_FILE):
                    opts["cookiefile"] = COOKIE_FILE
                with yt_dlp.YoutubeDL(opts) as ydl:
                    res = ydl.extract_info(f"ytsearch{limit}:{query}", download=False)
                items = [{"id": en["id"], "title": en.get("title", "Трек"), "artist": en.get("uploader", "YouTube"), "thumb": thumb_url(en["id"]), "url": watch_url(en["id"])} for en in res.get("entries", []) if en.get("id")]
                if auto and items:
                    wave_st.value = f"Волна: {query}"
                    play_item(items[0], items, 0)
                else:
                    wave_st.value = "Бесконечный поток под ваш вкус"
                    res_col.controls = [glass(r=16, p=10, click=lambda e, x=it, q=items, idx=i: play_item(x, q, idx), content=ft.Row([ft.Image(src=it["thumb"], width=46, height=46, border_radius=10, fit="cover"), ft.Column([ft.Text(it["title"], size=14, weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS), ft.Text(it["artist"], size=12, color=ft.Colors.WHITE_70, max_lines=1)], expand=True, spacing=2), ft.Icon(ft.Icons.PLAY_ARROW_ROUNDED, color="#FFFFFF")], spacing=10)) for i, it in enumerate(items)]
                page.update()
            except Exception as ex:
                wave_st.value = f"Ошибка: {str(ex)[:30]}"
                page.update()

        threading.Thread(target=work, daemon=True).start()

    def start_wave(e):
        seed = (st["favs"][0]["artist"] + " music mix") if st["favs"] else "top hits electronic phonk pop mix"
        fetch_yt(seed, 15, True)
    s_field = ft.TextField(hint_text="Поиск треков и альбомов...", border_radius=16, border_color=ft.Colors.with_opacity(0.25, "#FFFFFF"), bgcolor=ft.Colors.with_opacity(0.08, "#FFFFFF"), text_size=14, expand=True, on_submit=lambda e: fetch_yt(s_field.value.strip(), 12, False))
    body = ft.Container(expand=True)

    def full_player_view():
        cur_t = st["cur"]["title"] if st["cur"] else "Моя волна"
        return ft.Column(horizontal_alignment=ft.CrossAxisAlignment.CENTER, alignment=ft.MainAxisAlignment.SPACE_BETWEEN, controls=[
            ft.Row([ft.IconButton(ft.Icons.KEYBOARD_ARROW_DOWN_ROUNDED, icon_size=34, icon_color="#FFFFFF", on_click=lambda _: (st.update({"full": False}), render())), ft.Text("Моя волна", size=15, weight=ft.FontWeight.W_600), ft.IconButton(ft.Icons.QUEUE_MUSIC_ROUNDED, icon_size=26, icon_color="#FFFFFF", on_click=lambda _: (st.update({"full": False, "tab": 1}), render()))], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
            ft.Container(content=f_cov, border_radius=24, shadow=ft.BoxShadow(blur_radius=30, color=ft.Colors.with_opacity(0.5, "#000000"))),
            ft.Row([ft.Column([f_tit, f_art], expand=True, spacing=4), f_like], alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
            ft.Column([f_slid, ft.Row([f_tcur, f_ttot], alignment=ft.MainAxisAlignment.SPACE_BETWEEN)], spacing=0),
            ft.Row([
                ft.IconButton(ft.Icons.SKIP_PREVIOUS_ROUNDED, icon_size=42, icon_color="#FFFFFF", on_click=prev_track),
                ft.Container(width=72, height=72, border_radius=36, bgcolor="#FFFFFF", content=f_play, alignment=ft.Alignment(0, 0)),
                ft.IconButton(ft.Icons.SKIP_NEXT_ROUNDED, icon_size=42, icon_color="#FFFFFF", on_click=next_track),
            ], alignment=ft.MainAxisAlignment.SPACE_EVENLY),
            glass(r=22, p=14, click=lambda _: fetch_yt(cur_t + " mix", 15, True), content=ft.Column([
                ft.Text("Волна по треку", size=11, color=ft.Colors.WHITE_70),
                ft.Row([ft.Icon(ft.Icons.PLAY_ARROW_ROUNDED, size=18), ft.Text(cur_t, size=14, weight=ft.FontWeight.BOLD, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS, expand=True)]),
            ], horizontal_alignment=ft.CrossAxisAlignment.CENTER, spacing=2)),
        ])

    def home_view():
        fav_row = ft.Row(scroll=ft.ScrollMode.AUTO, spacing=10)
        if st["favs"]:
            for i, it in enumerate(st["favs"][:10]):
                fav_row.controls.append(glass(w=130, r=18, p=10, click=lambda e, x=it, idx=i: play_item(x, st["favs"], idx), content=ft.Column([ft.Image(src=it["thumb"], width=110, height=110, border_radius=12, fit="cover"), ft.Text(it["title"], size=12, weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS), ft.Text(it["artist"], size=10, color=ft.Colors.WHITE_60, max_lines=1)], spacing=4)))
        else:
            fav_row.controls.append(glass(r=16, p=14, content=ft.Text("Ставьте лайки трекам, они появятся здесь", size=12, color=ft.Colors.WHITE_70)))

        recs = [("Ночной драйв", "night drive synthwave phonk"), ("Чистый Hi-Res", "audiophile lossless acoustic"), ("Мировые хиты", "global top 50 hits"), ("Энергия", "upbeat electronic workout mix")]
        if st["favs"]:
            fa = st["favs"][0]["artist"]
            recs.insert(0, (f"Микс: {fa[:12]}", f"{fa} best songs"))

        alb_row = ft.Row(scroll=ft.ScrollMode.AUTO, spacing=12, controls=[glass(w=145, h=130, r=20, p=14, click=lambda e, query=q: fetch_yt(query, 15, True), content=ft.Column([ft.Container(width=38, height=38, border_radius=12, bgcolor=ft.Colors.with_opacity(0.35, st["acc"]), content=ft.Icon(ft.Icons.ALBUM_ROUNDED, color="#FFFFFF"), alignment=ft.Alignment(0, 0)), ft.Text(tit, size=14, weight=ft.FontWeight.BOLD, max_lines=2), ft.Text("Подборка", size=11, color=ft.Colors.WHITE_60)], alignment=ft.MainAxisAlignment.SPACE_BETWEEN)) for tit, q in recs])
        wave_card = ft.Container(border_radius=26, padding=20, on_click=start_wave, gradient=ft.LinearGradient(begin=ft.Alignment(-1, -1), end=ft.Alignment(1, 1), colors=[ft.Colors.with_opacity(0.45, st["acc"]), ft.Colors.with_opacity(0.15, "#5E5CE6")]), border=ft.Border.all(1.2, ft.Colors.with_opacity(0.35, "#FFFFFF")), blur=ft.Blur(st["blur"], st["blur"], ft.BlurTileMode.CLAMP), content=ft.Row([ft.Column([ft.Row([ft.Icon(ft.Icons.AUTO_AWESOME, color="#FFFFFF", size=22), ft.Text("Моя волна", size=22, weight=ft.FontWeight.BOLD)], spacing=8), wave_st], expand=True, spacing=6), ft.Container(width=52, height=52, border_radius=26, bgcolor="#FFFFFF", content=ft.Icon(ft.Icons.PLAY_ARROW_ROUNDED, color="#000000", size=32), alignment=ft.Alignment(0, 0))]))

        return ft.Column(scroll=ft.ScrollMode.AUTO, spacing=16, controls=[
            ft.Row([s_field, glass(r=16, p=10, click=lambda e: fetch_yt(s_field.value.strip(), 12, False), content=ft.Icon(ft.Icons.SEARCH_ROUNDED, color="#FFFFFF"))], spacing=8),
            wave_card, ft.Text("Мои понравившиеся", size=17, weight=ft.FontWeight.BOLD), fav_row,
            ft.Text("Альбомы, которые могут понравиться", size=17, weight=ft.FontWeight.BOLD), alb_row, res_col, ft.Container(height=150),
        ])

    def favs_view():
        col = ft.Column(spacing=10)
        if not st["favs"]:
            col.controls.append(glass(r=20, p=20, content=ft.Text("Пока пусто. Нажмите сердечко в плеере.", size=14, color=ft.Colors.WHITE_70)))
        else:
            col.controls = [glass(r=18, p=10, click=lambda e, x=it, idx=i: play_item(x, st["favs"], idx), content=ft.Row([ft.Image(src=it["thumb"], width=50, height=50, border_radius=12, fit="cover"), ft.Column([ft.Text(it["title"], size=14, weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS), ft.Text(it["artist"], size=12, color=ft.Colors.WHITE_70)], expand=True, spacing=3), ft.Icon(ft.Icons.FAVORITE_ROUNDED, color=st["acc"], size=20)], spacing=12)) for i, it in enumerate(st["favs"])]
        return ft.Column(scroll=ft.ScrollMode.AUTO, spacing=14, controls=[ft.Text("Понравившаяся музыка", size=22, weight=ft.FontWeight.BOLD), ft.Text(f"Треков: {len(st['favs'])}", size=13, color=ft.Colors.WHITE_60), col, ft.Container(height=150)])

    def settings_view():
        def set_th(acc, bg):
            st["acc"], st["bg"] = acc, bg
            m_prog.color = acc
            upd_like()
            render()

        ck_field = ft.TextField(hint_text="Вставьте cookies.txt от YouTube Music...", multiline=True, min_lines=2, max_lines=4, text_size=12, border_radius=12)
        ck_stat = ft.Text("Аккаунт подключен" if os.path.exists(COOKIE_FILE) else "Аккаунт не привязан", size=12, color="#30D158" if os.path.exists(COOKIE_FILE) else ft.Colors.WHITE_70)

        def save_ck(e):
            if ck_field.value.strip():
                with open(COOKIE_FILE, "w", encoding="utf-8") as f:
                    f.write(ck_field.value.strip())
                ck_stat.value, ck_stat.color = "Аккаунт YouTube Music сохранен!", "#30D158"
                page.update()

        res = subprocess.run(["su", "-c", "id"], capture_output=True, text=True)
        r_ok = "uid=0" in res.stdout
        th_row = ft.Row([
            ft.GestureDetector(on_tap=lambda _: set_th("#FF2D55", ["#0B0F19", "#2A0E24", "#0D1B2A"]), content=ft.Container(width=42, height=42, border_radius=21, bgcolor="#FF2D55", border=ft.Border.all(2, "#FFFFFF"))),
            ft.GestureDetector(on_tap=lambda _: set_th("#0A84FF", ["#060D1A", "#0A2540", "#09192F"]), content=ft.Container(width=42, height=42, border_radius=21, bgcolor="#0A84FF", border=ft.Border.all(2, "#FFFFFF"))),
            ft.GestureDetector(on_tap=lambda _: set_th("#30D158", ["#07140E", "#0E2E20", "#081C15"]), content=ft.Container(width=42, height=42, border_radius=21, bgcolor="#30D158", border=ft.Border.all(2, "#FFFFFF"))),
            ft.GestureDetector(on_tap=lambda _: set_th("#BF5AF2", ["#11091C", "#281142", "#120D24"]), content=ft.Container(width=42, height=42, border_radius=21, bgcolor="#BF5AF2", border=ft.Border.all(2, "#FFFFFF"))),
        ], spacing=16)

        return ft.Column(scroll=ft.ScrollMode.AUTO, spacing=16, controls=[
            ft.Text("Настройки", size=22, weight=ft.FontWeight.BOLD),
            glass(r=22, p=18, content=ft.Column([ft.Text("Аккаунт YouTube Music", size=15, weight=ft.FontWeight.W_600), ck_stat, ck_field, ft.Button("Сохранить Cookies", on_click=save_ck)], spacing=8)),
            glass(r=22, p=18, content=ft.Column([
                ft.Text("Акцент Liquid Glass", size=15, weight=ft.FontWeight.W_600), th_row, ft.Divider(color=ft.Colors.WHITE_12),
                ft.Text(f"Размытие стекла (Blur): {st['blur']}", size=14),
                ft.Slider(min=0, max=35, value=st["blur"], active_color=st["acc"], on_change_end=lambda e: (st.update({"blur": int(e.control.value)}), render())),
                ft.Text(f"Плотность стекла: {int(st['op'] * 100)}%", size=14),
                ft.Slider(min=0.04, max=0.30, value=st["op"], active_color=st["acc"], on_change_end=lambda e: (st.update({"op": round(float(e.control.value), 2)}), render())),
            ], spacing=10)),
            glass(r=22, p=18, content=ft.Row([ft.Icon(ft.Icons.SECURITY_ROUNDED, color="#30D158" if r_ok else "#FF453A"), ft.Column([ft.Text("Root-права (Xiaomi 13 Ultra)", size=14, weight=ft.FontWeight.W_600), ft.Text("Активны (uid=0)" if r_ok else "Не выданы", size=12, color=ft.Colors.WHITE_70)], expand=True)], spacing=12)),
            ft.Container(height=150),
        ])

    def build_dock():
        def nav(ico, lbl, idx):
            act = st["tab"] == idx
            c = st["acc"] if act else ft.Colors.WHITE_70
            return ft.Container(expand=True, padding=ft.Padding(0, 6, 0, 6), border_radius=18, bgcolor=ft.Colors.with_opacity(0.16, st["acc"]) if act else None, on_click=lambda _: (st.update({"tab": idx}), render()), content=ft.Column([ft.Icon(ico, color=c, size=24), ft.Text(lbl, size=11, color=c, weight=ft.FontWeight.W_600 if act else ft.FontWeight.NORMAL)], horizontal_alignment=ft.CrossAxisAlignment.CENTER, spacing=2))

        m_bar = glass(r=20, p=8, click=lambda _: (st.update({"full": True}), render()), content=ft.Column([ft.Row([m_cov, ft.Column([m_tit, m_sub], expand=True, spacing=2), m_like, m_play], spacing=8), m_prog], spacing=4))
        dock = glass(r=26, p=6, content=ft.Row([nav(ft.Icons.HOME_ROUNDED, "Меню", 0), nav(ft.Icons.FAVORITE_ROUNDED, "Любимое", 1), nav(ft.Icons.TUNE_ROUNDED, "Настройки", 2)], spacing=6))
        return ft.Column([m_bar, dock], spacing=8)
    bg_box = ft.Container(expand=True, gradient=ft.LinearGradient(begin=ft.Alignment(-1, -1), end=ft.Alignment(1, 1), colors=st["bg"]))

    def render():
        bg_box.gradient.colors = st["bg"]
        if st["full"]:
            bg_box.content = ft.SafeArea(expand=True, content=ft.Container(padding=ft.Padding(20, 10, 20, 20), expand=True, content=full_player_view()))
        else:
            body.content = home_view() if st["tab"] == 0 else (favs_view() if st["tab"] == 1 else settings_view())
            bg_box.content = ft.SafeArea(expand=True, content=ft.Container(padding=ft.Padding(16, 10, 16, 10), expand=True, content=ft.Stack([body, ft.Container(content=build_dock(), bottom=0, left=0, right=0)])))
        page.update()

    page.add(bg_box)
    render()

ft.run(main)

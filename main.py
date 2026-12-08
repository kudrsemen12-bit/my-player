import os
import subprocess
import flet as ft
import flet_audio as fta

def main(page: ft.Page):
    page.title = "13 Ultra Player"
    page.theme_mode = ft.ThemeMode.DARK
    page.padding = 20

    music_dir = "/storage/emulated/0/Music"
    audio = fta.Audio(autoplay=False, volume=1.0)
    page.services.append(audio)

    track_title = ft.Text("Выберите трек", size=18, weight=ft.FontWeight.BOLD)
    root_status = ft.Text("Root: не проверен", size=14, color=ft.Colors.GREY_400)
    tracks_view = ft.ListView(expand=True, spacing=8)

    def play_song(path, name):
        audio.src = path
        audio.play()
        track_title.value = f"Играет: {name}"
        page.update()

    def check_root(e):
        res = subprocess.run(["su", "-c", "id"], capture_output=True, text=True)
        root_status.value = "Root: ДОСТУПЕН (uid=0)" if "uid=0" in res.stdout else "Root: нет доступа"
        root_status.color = ft.Colors.GREEN_400 if "uid=0" in res.stdout else ft.Colors.RED_400
        page.update()

    if os.path.exists(music_dir):
        for f in sorted(os.listdir(music_dir)):
            if f.lower().endswith((".mp3", ".flac", ".wav", ".ogg", ".m4a")):
                full_path = os.path.join(music_dir, f)
                tracks_view.controls.append(
                    ft.ListTile(
                        leading=ft.Icon(ft.Icons.MUSIC_NOTE, color=ft.Colors.BLUE_400),
                        title=ft.Text(f, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                        on_click=lambda e, p=full_path, n=f: play_song(p, n),
                    )
                )

    controls = ft.Row(
        [
            ft.IconButton(ft.Icons.PAUSE_CIRCLE, icon_size=40, on_click=lambda _: audio.pause()),
            ft.IconButton(ft.Icons.PLAY_CIRCLE, icon_size=40, on_click=lambda _: audio.resume()),
            ft.Button("Тест Root", on_click=check_root),
        ],
        alignment=ft.MainAxisAlignment.CENTER,
    )

    page.add(track_title, root_status, controls, ft.Divider(), tracks_view)

ft.run(main)

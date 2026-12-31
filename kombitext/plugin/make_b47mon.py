#!/usr/bin/env python3
"""Writes the "B47 Монитор" plugin's description (src/b47mon.cpp has the logic; src/monitor.h the readings; the ids must agree):
  B47Mon.xml       My Vehicle -> B47 Монитор -> Двигател / DPF / Турбо / Впръскване / Акумулатор / Скоростна кутия /
                   Грешки / Схема DPF / Схема дюзи / Схема акумулатор, full-screen pages for a 1280 x 480 screen (G31)
  B47Mon.manifest  the plugin entry
  B47Mon_ALL_Images.zip  the schemes' pictures (drawn here; <image id>.png, as iDriveDeck's *_ALL_Images.zip)
  the titles (entry, pages) are text ids 21..31 of KombiMenu_ALL_Texts.zip (make_menu.py writes them; kombitext.sh mon on
  copies the zip in as B47Mon_ALL_Texts.zip)
The captions and button texts are textIdModels from the same text file: the HMI shows a Richtext model's string as
Latin-1, so the values (src/monitor.h) are ASCII / Latin-1 and every Bulgarian word comes from the text file. The layout (property 20 x, 21 y, 9 width, 10 height) follows iDriveDeck 0.8.1's DPFDeck.xml (MIT).
Usage: make_b47mon.py <out dir>"""
import io, os, sys, zipfile

TITLE = 'B47 Монитор'
# (page, title, english state text, [labels]); page p's state is 100 + p, its button's raAction 30 + p, cell i's value model
# 40 + 10 p + i (src/monitor.h kReadings), its caption model and text id the value's + 100. A label starting with "*"
# takes a whole row (the gearbox's clutches A..E, the fault codes). The schemes (8..10) place their cells and pictures
# themselves (SCHEMES).
PAGES = [
    (1, 'Двигател', 'Engine', ['Антифриз', 'Масло', 'Обороти', 'Ниво на маслото', 'Налягане масло', 'Гориво',
                              'Турбо', 'Горивна рейка', 'Всмукан въздух']),
    (2, 'DPF', 'DPF', ['Сажди', 'Пепел', 'Регенерация', 'Преди DPF', 'Разлика налягане', 'От регенерация',
                       'Регенерации', 'Ресурс DPF']),
    (3, 'Турбо', 'Turbo', ['Налягане', 'Желано налягане', 'Турбина', 'Въздушна маса',
                           'След интеркулера', 'Всмукан въздух', 'Абсолютно', 'Атмосферно', 'Обороти']),
    (4, 'Впръскване', 'Injection', ['Горивна рейка', 'Желано в рейка', 'Впръскано', 'Цилиндър 1', 'Цилиндър 2',
                                    'Цилиндър 3', 'Цилиндър 4', 'Гориво', 'Среден разход']),
    (5, 'Акумулатор', 'Battery', ['Заряд', 'Напрежение', 'Напрежение DDE', 'Навън']),
    (6, 'Скоростна кутия', 'Gearbox', ['Масло на кутията', '*Пълнене на съединителите A-E',
                                       '*Бързо пълнене A-E']),
    (7, 'Грешки', 'Faults', ['*Двигател (DDE)      * = активна в момента', '*Скоростна кутия (EGS)']),
    (8, 'Схема DPF', 'DPF scheme', ['Сажди', 'Разлика налягане', 'Пепел', 'Преди DPF', 'Регенерация']),
    (9, 'Схема дюзи', 'Injectors', ['Горивна рейка', 'Желано в рейка', 'Впръскано', 'Цилиндър 1', 'Цилиндър 2',
                                    'Цилиндър 3', 'Цилиндър 4']),
    (10, 'Схема акумулатор', 'Battery scheme', ['Заряд', 'Напрежение', 'Напрежение DDE', 'Навън']),
]

# the pictures: model 400 + j shows image base + frame (frames 0..20, src/b47mon.cpp kImageBase, src/monitor.h); the
# static ones (frames None) always the base
FRAMES = 21
IMAGES = [  # (model, page, base, (x, y, w, h), frames)
    (400, 8, 61000, (54, 192, 1114, 140), FRAMES),             # the DPF: soot 0..40 g
    (401, 9, 61100, (54, 304, 260, 30), FRAMES),               # the needles: correction -1..+1 mg
    (402, 9, 61100, (334, 304, 260, 30), FRAMES),
    (403, 9, 61100, (614, 304, 260, 30), FRAMES),
    (404, 9, 61100, (894, 304, 260, 30), FRAMES),
    (405, 10, 61200, (54, 76, 342, 360), FRAMES),              # the battery: charge 0..100 %
    (406, 9, 61300, (54, 190, 1114, 110), None),               # the rail and the injectors
]
INJ_X = [54 + 280 * k for k in range(4)]
SCHEMES = {  # page: (caption x, caption y, value y, width) of each label
    8: [(54, 76, 123, 342), (440, 76, 123, 342), (826, 76, 123, 342),
        (54, 340, 387, 342), (440, 340, 387, 342)],
    9: [(54, 76, 123, 342), (440, 76, 123, 342), (826, 76, 123, 342)] + [(x, 340, 387, 260) for x in INJ_X],
    10: [(440, 76, 123, 342), (826, 76, 123, 342), (440, 208, 255, 342), (826, 208, 255, 342)],
}
STATUS = 49
CAPTION = 100


def value_model(page, i):
    return 40 + 10 * page + i


TEXTS = {21: TITLE}   # in KombiMenu_ALL_Texts.zip (make_menu.py adds them)
TEXT_MODELS = {10: 21}
for _page, _title, _, _labels in PAGES:
    TEXTS[21 + _page] = _title
    TEXT_MODELS[10 + _page] = 21 + _page       # the page's title
    TEXT_MODELS[300 + _page] = 21 + _page      # its button
    for _i, _label in enumerate(_labels):
        _m = value_model(_page, _i) + CAPTION
        TEXTS[_m] = _label.lstrip('*')
        TEXT_MODELS[_m] = _m
COLS = [54, 440, 826]
ROWS = [(76, 123), (208, 255), (340, 387)]
CARD_W = 342
WIDE_W = 1114


def cells(page, labels):
    """(x, caption y, value y, width) of each label: three to a row, a "*" label a row of its own; a scheme its own"""
    if page in SCHEMES:
        assert len(SCHEMES[page]) == len(labels)
        return SCHEMES[page]
    return grid(labels)


def grid(labels):
    out, col, row = [], 0, 0
    for label in labels:
        if label.startswith('*'):
            if col:
                row, col = row + 1, 0
            out.append((COLS[0], ROWS[row][0], ROWS[row][1], WIDE_W))
            row += 1
            continue
        out.append((COLS[col], ROWS[row][0], ROWS[row][1], CARD_W))
        col += 1
        if col == 3:
            row, col = row + 1, 0
    assert row <= len(ROWS) and (row < len(ROWS) or col == 0), 'too many cells'
    return out


def props(x, y, w, h):
    return ['            <properties>',
            '              <property id="20" value="%d" />' % x,
            '              <property id="21" value="%d" />' % y,
            '              <property id="9" value="%d" />' % w,
            '              <property id="10" value="%d" />' % h,
            '            </properties>']


def xml():
    o = ['<?xml version="1.0" encoding="utf-8"?>',
         '<!-- B47 Монитор (src/b47mon.cpp), generated by plugin/make_b47mon.py -->',
         '<pluginApps>',
         '  <pluginApp applicationType="VehicleInformation" applicationWeight="222" text="B47" textModel="10">',
         '    <entryButton id="1" action="10" model="10" text="B47" />',
         '    <actions>',
         '      <hmiAction id="10" target="100" />']
    for page, _, _, _ in PAGES:
        o += ['      <combinedAction id="%d">' % (1030 + page),
              '        <actions>',
              '          <raAction id="%d" />' % (30 + page),
              '          <hmiAction id="%d" target="%d" />' % (2030 + page, 100 + page),
              '        </actions>',
              '      </combinedAction>']
    o += ['    </actions>', '    <models>']
    o += ['      <textIdModel id="%d" textId="%d"><synonyms/></textIdModel>' % kv for kv in sorted(TEXT_MODELS.items())]
    rich = [STATUS]
    for page, _, _, labels in PAGES:
        rich += [value_model(page, i) for i in range(len(labels))]
    o += ['      <raDataModel id="%d" modelType="Richtext" />' % m for m in rich]
    o += ['      <imageIdModel id="%d" imageId="%d" />' % (m, base) for m, _, base, _, _ in IMAGES]
    o += ['    </models>', '    <hmiStates>',
          '      <hmiState id="100" text="B47" textModel="10">', '        <components>']
    for page, _, _, _ in PAGES:
        o.append('          <button id="%d" action="%d" text="" model="%d" />' % (110 + page, 1030 + page, 300 + page))
    o += ['        </components>', '      </hmiState>']
    for page, _, english, labels in PAGES:
        state = 100 + page
        o += ['      <hmiState id="%d" parentId="100" text="%s" textModel="%d">' % (state, english, 10 + page),
              '        <components>',
              '          <label id="%d" model="%d">' % (state * 10, STATUS)]
        o += props(54, 18, 1114, 40) + ['          </label>']
        for model, on, _, (x, y, w, h), _ in IMAGES:
            if on == page:
                o.append('          <image id="%d" model="%d">' % (state * 100 + 90 + model - 400, model))
                o += props(x, y, w, h)[:-1] + ['              <property id="2" value="false" />',
                                               '              <property id="3" value="true" />',
                                               '            </properties>', '          </image>']
        for i, (x, ly, vy, w) in enumerate(cells(page, labels)):
            model = value_model(page, i)
            o.append('          <label id="%d" model="%d">' % (state * 100 + i, model + CAPTION))
            o += props(x, ly, w, 45) + ['          </label>']
            o.append('          <label id="%d" model="%d">' % (state * 100 + 50 + i, model))
            o += props(x, vy, w, 60) + ['          </label>']
        o += ['        </components>', '      </hmiState>']
    o += ['    </hmiStates>', '  </pluginApp>', '</pluginApps>', '']
    return '\n'.join(o)


MANIFEST = '''<?xml version="1.0" encoding="utf-8"?>
<plugin>
	<name>B47Mon</name>
	<type>App</type>
	<file>{pluginDir}/B47Mon</file>
	<config>
		<autoStart>yes</autoStart>
		<dependencies>
			<pluginAppConnector>
				<type>Etch</type>
				<id>212</id>
				<asyncCallbacks>yes</asyncCallbacks>
			</pluginAppConnector>
		</dependencies>
		<parameters>
			<DescFile>{pluginDir}/B47Mon.xml</DescFile>
			<TextDBFile>{pluginDir}/B47Mon_ALL_Texts.zip</TextDBFile>
			<ImageDBFile>{pluginDir}/B47Mon_ALL_Images.zip</ImageDBFile>
		</parameters>
	</config>
</plugin>
'''


# ---- the pictures (original drawings, Pillow) ----------------------------------------------------------------------------
METAL, LINE, DARK = (150, 158, 168, 255), (190, 198, 208, 255), (30, 34, 40, 255)
GREEN, AMBER, RED, GREY = (76, 175, 80, 255), (230, 150, 40, 255), (215, 60, 50, 255), (110, 116, 124, 255)


def dpf(frame):
    """the filter from the side, gas from the left; soot fills its channels from below (frame 20 = 40 g)"""
    from PIL import Image, ImageDraw
    im = Image.new('RGBA', (1114, 140))
    d = ImageDraw.Draw(im)
    cy = 70
    d.rectangle((0, cy - 18, 150, cy + 18), fill=METAL)                       # the pipe in
    d.polygon([(150, cy - 18), (230, 10), (230, 130), (150, cy + 18)], fill=METAL)
    d.rectangle((964, cy - 18, 1114, cy + 18), fill=METAL)                    # the pipe out
    d.polygon([(884, 10), (964, cy - 18), (964, cy + 18), (884, 130)], fill=METAL)
    d.rounded_rectangle((226, 6, 888, 134), radius=18, fill=DARK, outline=LINE, width=4)
    level = round(96 * frame / 20)
    colour = GREY if frame < 12 else AMBER if frame < 16 else RED
    if level:
        d.rectangle((246, 118 - level, 868, 118), fill=colour)
    for x in range(246, 869, 16):                                             # the channels' walls
        d.line((x, 22, x, 118), fill=(70, 76, 84, 255), width=2)
    d.rectangle((246, 22, 868, 118), outline=(90, 96, 104, 255), width=2)
    for x in (40, 100, 1004, 1064):                                           # the gas's way
        d.polygon([(x, cy - 10), (x + 22, cy), (x, cy + 10)], fill=DARK)
    return im


def needle(frame):
    """a scale from -1 to +1 mg with a dot at the injector's correction (frame 10 = 0)"""
    from PIL import Image, ImageDraw
    im = Image.new('RGBA', (260, 30))
    d = ImageDraw.Draw(im)
    d.line((10, 15, 250, 15), fill=GREY, width=3)
    for f, h in ((0, 8), (5, 5), (10, 11), (15, 5), (20, 8)):
        x = 10 + 12 * f
        d.line((x, 15 - h, x, 15 + h), fill=LINE, width=2)
    off = abs(frame - 10)
    colour = GREEN if off <= 3 else AMBER if off <= 6 else RED
    x = 10 + 12 * frame
    d.ellipse((x - 9, 6, x + 9, 24), fill=colour, outline=(255, 255, 255, 255), width=2)
    return im


def rail():
    """the common rail with the four injectors below it, at the needles' places"""
    from PIL import Image, ImageDraw
    im = Image.new('RGBA', (1114, 110))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((40, 6, 1074, 30), radius=12, fill=METAL, outline=LINE, width=2)
    d.rectangle((0, 14, 40, 22), fill=METAL)                                  # from the pump
    for k in range(4):
        cx = 280 * k + 130
        d.rectangle((cx - 4, 30, cx + 4, 40), fill=METAL)
        d.rounded_rectangle((cx - 16, 40, cx + 16, 86), radius=6, fill=(120, 128, 138, 255), outline=LINE, width=2)
        d.rectangle((cx - 16, 50, cx + 16, 56), fill=(70, 130, 200, 255))  # the coil
        d.polygon([(cx - 8, 86), (cx + 8, 86), (cx + 3, 98), (cx - 3, 98)], fill=METAL)
        for dx in (-14, 0, 14):                                               # the spray
            d.line((cx, 99, cx + dx, 109), fill=(120, 170, 230, 255), width=2)
    return im


def battery(frame):
    """a battery filled from below with its charge (frame 20 = 100 %)"""
    from PIL import Image, ImageDraw
    im = Image.new('RGBA', (342, 360))
    d = ImageDraw.Draw(im)
    d.rectangle((96, 30, 136, 50), fill=METAL)                                # the terminals
    d.rectangle((206, 30, 246, 50), fill=METAL)
    d.line((106, 16, 126, 16), fill=LINE, width=4)                            # -
    d.line((216, 16, 236, 16), fill=LINE, width=4)                            # +
    d.line((226, 6, 226, 26), fill=LINE, width=4)
    d.rounded_rectangle((60, 50, 282, 350), radius=16, fill=DARK, outline=LINE, width=4)
    level = round(276 * frame / 20)
    colour = RED if frame <= 6 else AMBER if frame <= 10 else GREEN
    if level:
        d.rectangle((72, 338 - level, 270, 338), fill=colour)
    for k in range(1, 10):                                                    # tenths
        y = 338 - round(27.6 * k)
        d.line((72, y, 82, y), fill=LINE, width=2)
        d.line((260, y, 270, y), fill=LINE, width=2)
    return im


def pictures():
    """{image id: picture}; the four needles share one set"""
    out = {61300: rail()}
    for base, draw in ((61000, dpf), (61100, needle), (61200, battery)):
        for f in range(FRAMES):
            out[base + f] = draw(f)
    return out


def images_zip(path):
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as z:
        for ident, im in sorted(pictures().items()):
            buf = io.BytesIO()
            im.save(buf, format='PNG', optimize=True)
            info = zipfile.ZipInfo('%d.png' % ident, date_time=(2026, 12, 31, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, buf.getvalue())


def main(out):
    with open(os.path.join(out, 'B47Mon.xml'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(xml())
    with open(os.path.join(out, 'B47Mon.manifest'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(MANIFEST)
    images_zip(os.path.join(out, 'B47Mon_ALL_Images.zip'))


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__)))

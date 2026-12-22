---
name: wildberries-search
description: Поиск и выбор товаров на wildberries.ru через Chrome/research_mcp browser_raw — URL-параметры фильтров (объём, цена в копейках, срок доставки, бренд, категория, «Оригинал»), сортировки (популярность, быстрее, рейтинг, цена, новинки), извлечение карточек и цен с WB-Кошельком, карточка товара (цена, продавец, доставка, гарантия, характеристики), страница продавца (рейтинг, число оценок, продано, % выкупа), отзывы и сортировка по низкой оценке, оценка риска и выбор оптимального варианта. Использовать для любых товаров Wildberries, когда нужен поиск по критериям, сравнение продавцов, проверка отзывов и обоснованный выбор.
---

# Wildberries Search — навык поиска, сравнения и выбора товара

## 1. Когда использовать

- Нужно найти товар по запросу и отфильтровать по цене, объёму, бренду, сроку доставки.
- Нужно сравнить цены, продавцов и сроки у разных карточек одной модели.
- Нужно прочитать отзывы и оценить риск брака.
- Нужно выбрать «самый оптимальный» вариант: дешевле/быстрее/надёжнее.

Предполагается: Chrome запущен, пользователь авторизован на `wildberries.ru`, доступен `research_mcp_browser_raw` (Browser MCP через research_mcp).

Все browser-команды ниже передавай через инструмент `research_mcp_browser_raw` в аргументе `commands` (команды построчно: `goto`, `click`, `eval`, `get text` и т.п.).

---

## 2. Базовые URL и параметры

### Поиск

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=<запрос>
```

Пример:

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=ssd+128gb
```

`search` — обязательный параметр. `page=N` в URL **не переключает** выдачу: сайт использует бесконечную прокрутку, а `page` игнорируется API. Для следующей порции — `scroll bottom`.

### Сортировка

Значения проверены кликом по UI и по URL:

| Что | Параметр |
|---|---|
| По популярности (по умолчанию) | `sort=popular` |
| **Быстрее** | `sort=dlvrtime` |
| По рейтингу | `sort=rate` |
| **По возрастанию цены** | `sort=priceup` |
| **По убыванию цены** | `sort=pricedown` |
| По новинкам | `sort=newly` |

Пример:

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=ssd+128gb&sort=priceup
```

> Важно: `sort=rating` и `sort=new` **не работают** — нужны `rate` и `newly`.

### Цена

Параметр `priceU`, значения — **в копейках**, разделитель — **точка с запятой**:

```text
priceU=<min_копейки>;<max_копейки>
```

Пример: 2 000–3 000 ₽:

```text
priceU=200000;300000
```

Открытый диапазон — пустая часть:

```text
priceU=;300000
priceU=200000;
```

> `priceU=2000,3000` (без ×100, через запятую) даёт «Цена: от NaN до NaN». Формат критичен.

### Срок доставки

Параметр `fdlvr`:

| Фильтр в UI | Значение |
|---|---|
| Послезавтра | `fdlvr=58` |
| До 3 дней | `fdlvr=82` |
| До 5 дней | `fdlvr=130` |
| До 7 дней | `fdlvr=178` |
| До 9 дней | `fdlvr=226` |
| Любой | параметр не ставится |

Пример:

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=ssd+128gb&fdlvr=82
```

### Объём / характеристики

Фильтры задаются как `f<ID>=<valueID>`. Для SSD:

| Фильтр | Параметр | Пример значения |
|---|---|---|
| Объем накопителя | `f210329` | `210335` — 128 ГБ |
| Категория | `xsubject` | `5320` — Внутренние SSD-накопители |
| Бренд | `fbrand` | `828596` — Kingspec |
| Оригинал | `foriginal` | `1` |
| Модель | `f5023` | значения по категории |
| Интерфейс | `f13894` | значения по категории |
| Форм-фактор | `f14093` | значения по категории |
| Гарантийный срок | `f9623` | значения по категории |
| Тип памяти | `f243462` | значения по категории |

Пример «128 ГБ, только внутренние SSD, дешевле»:

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=ssd+128gb&f210329=210335&xsubject=5320&sort=priceup
```

Несколько значений — через запятую: `fbrand=828596,24558`.

---

## 3. Как узнать ID фильтра и значение

1. Открыть страницу поиска.
2. Нажать «Все фильтры» или конкретный фильтр (например «Объем накопителя»).
3. Кликнуть нужное значение (или «Показать товары»).
4. Посмотреть запрос к API:

```text
requests --filter "resultset=filters"
```

В URL запроса появятся параметры вида:

```text
...&f210329=210335&fbrand=828596&xsubject=5320&priceU=200000%3B300000
```

Это и есть имя фильтра и ID значения. Их можно переносить в URL.

Дополнительно: классы фильтров на панели имеют вид `filters-desktop__item--f210329`, что сразу показывает ID.

> Для быстрых фильтров (`Оригинал`, сортировка) URL обновляется; для фильтров в модальном окне — не всегда, но прямой URL с параметром работает.

---

## 4. Извлечение списка товаров (поиск)

Карточки — `div[class^="catalogCard--"]` (хеш класса меняется; используйте префикс).

Универсальный сниппет:

```js
() => {
  const out = [];
  const seen = new Set();
  const num = (s) => {
    const m = s && s.match(/[\d\s\u00a0]+/);
    return m ? +m[0].replace(/[\s\u00a0]/g, '') : null;
  };

  document.querySelectorAll('div[class^="catalogCard--"]').forEach(c => {
    const link = c.querySelector('a[data-testid="product-card-link"], a[href*="/catalog/"][href*="detail.aspx"]');
    const href = link ? link.getAttribute('href').split('?')[0] : '';
    const title = c.querySelector('h2')?.innerText.replace(/[\s\u00a0]+/g, ' ').trim() || '';
    if (!title) return;

    const ins = c.querySelector('ins[data-testid="product-card-current-price"]');
    const del = c.querySelector('del');
    const rating = c.querySelector('[data-testid="catalogCardRating"]')?.textContent.trim() || '';
    const reviews = c.querySelector('[data-testid="catalogCardCommentCount"]')
      ?.textContent.replace(/[^\d]/g, '') || '';
    const delivery = [...c.querySelectorAll('a[href*="/lk/basket"]')]
      .map(a => a.innerText.replace(/[\s\u00a0]+/g, ' ').trim())
      .filter(Boolean).pop() || '';
    const badges = [...c.querySelectorAll('.mo-badge__text')]
      .map(b => b.innerText.replace(/[\s\u00a0]+/g, ' ').trim());

    const txt = c.innerText.replace(/[\s\u00a0]+/g, ' ');
    const key = href || title;
    if (seen.has(key)) return;
    seen.add(key);

    out.push({
      title: title.slice(0, 80),
      price: num(ins && ins.textContent),   // цена с WB Кошельком, если есть подпись
      old: num(del && del.textContent),     // цена без кошелька / старая
      wallet: /с WB Кошельком/.test(txt),
      rating,
      reviews: +reviews || 0,
      delivery,
      badges,
      href
    });
  });

  return out;
}
```

### Что означают цены в карточке

Типичный текст:

```text
РАСПРОДАЖА КЕШБЭК 25 вб 2 334 ₽ 2 900 ₽ с WB Кошельком
```

- `ins[data-testid="product-card-current-price"]` — **2 334 ₽** — цена, действующая с WB Кошельком (если есть подпись «с WB Кошельком»).
- `del` — **2 900 ₽** — цена без WB Кошелька / старая.
- «КЕШБЭК 25 вб» — баллы WB за покупку.

Если подписи «с WB Кошельком» нет, первая цена — обычная.

Если у вас **всегда есть WB Кошелек**, фактическая цена — это `ins` (цена с кошельком). `del` — справочная цена без кошелька / старая. Сравнивайте кандидатов по `ins`.

### Бейджи

- `РАСПРОДАЖА` — акция.
- `ХОРОШАЯ ЦЕНА` — WB считает цену хорошей.
- `КЕШБЭК N вб` — кешбэк баллами.
- `СЕЙЧАС ДЕШЕВЛЕ` — цена снижена.
- «Осталось N шт» — текст в `span[class*="thermometerText"]`.

### Бесконечная прокрутка

```text
scroll bottom
wait 2500
scroll bottom
wait 2500
scroll bottom
wait 2500
```

За один «подгруз» добавляется ~30–60 карточек. Проверяйте количество:

```js
() => document.querySelectorAll('div[class^="catalogCard--"]').length
```

---

## 5. Карточка товара: цена, продавец, доставка, гарантия

URL: `https://www.wildberries.ru/catalog/<nmId>/detail.aspx`

```js
() => {
  const g = (s) => {
    const e = document.querySelector(s);
    return e ? e.innerText.replace(/[\s\u00a0]+/g, ' ').trim() : '';
  };

  const reviewsLink = document.querySelector('[data-testid="product-header-reviews"]');
  const sellerLink = document.querySelector('[data-testid="product-seller-link"]');

  const chars = [...document.querySelectorAll('tr[data-testid="product-characteristic-row"]')]
    .map(r => r.dataset.characteristic + ': ' +
      r.querySelector('td')?.innerText.replace(/[\s\u00a0]+/g, ' ').trim());

  return {
    price: g('[data-testid="product-price-wallet"]'),
    old: g('[class*="priceBlockOldPrice"]'),
    rating: g('[data-testid="product-line-rating"]'),
    reviewsHref: reviewsLink ? reviewsLink.getAttribute('href') : '',
    seller: g('[data-testid="product-seller-link"]') || g('[aria-label="Информация о продавце"]'),
    sellerHref: sellerLink ? sellerLink.getAttribute('href') : '',
    delivery: g('[class*="productPageDelivery"]'),
    chars: chars.slice(0, 20)
  };
}
```

Пример результата:

```json
{
  "price": "2 334 ₽",
  "old": "2 900 ₽",
  "rating": "4,8 · 8 798 оценок",
  "seller": "QOPP - официальный магазин 4,8",
  "sellerHref": "/seller/346976",
  "delivery": "Послезавтра, склад WB",
  "chars": ["Модель: Q600S", "Гарантийный срок: 5 лет", "Объем накопителя: 128 ГБ"]
}
```

### Продавец

- Если есть `[data-testid="product-seller-link"]` — это продавец, ссылка `/seller/<id>`.
- Если ссылки нет, а `[aria-label="Информация о продавце"]` содержит `WILDBERRIES` — товар продаёт сам Wildberries (надёжный возврат, но не официальный магазин бренда).
- Название вида `QOPP - официальный магазин` — официальный магазин бренда.

### Доставка

`div[class*="productPageDelivery"]`:

```text
Послезавтра, склад WB
6 декабря, склад WB
С 17 декабря, склад WB
```

- «склад WB» — доставка со склада Wildberries.
- «С 17 декабря» — длинная доставка (фактически предзаказ/редкий товар).

### Характеристики

Строки таблицы:

```html
<tr data-testid="product-characteristic-row" data-characteristic="Гарантийный срок">
  <th>Гарантийный срок</th><td>5 лет</td>
</tr>
```

Извлекать `data-characteristic` + `td`.

---

## 6. Страница продавца

URL: `https://www.wildberries.ru/seller/<id>`

Пример текста:

```text
QOPP - официальный магазин 4,8 49 986 оценок 205 139 товаров продано 85% заказов выкуплено 4 года на Wildberries
```

Критерии:

- рейтинг продавца ≥ 4.7;
- число оценок ≥ 5 000;
- «товаров продано» ≥ 50 000;
- «% заказов выкуплено» ≥ 85%;
- «N лет на Wildberries» ≥ 2;
- «официальный магазин» — плюс.

Сниппет:

```js
() => {
  const t = document.body.innerText.replace(/[\s\u00a0]+/g, ' ');
  return {
    rating: (t.match(/(\d,\d)\s+\d[\d\s]*оценок/) || [])[1] || '',
    ratingsCount: (t.match(/([\d\s]+) оценок/) || [])[1] || '',
    sold: (t.match(/([\d\s]+) товаров продано/) || [])[1] || '',
    redeemed: (t.match(/(\d+)% заказов выкуплено/) || [])[1] || '',
    years: (t.match(/(\d+) года? на Wildberries/) || [])[1] || ''
  };
}
```

---

## 7. Отзывы: рейтинг, сортировка, низкие оценки

URL берётся из `product-header-reviews`:

```text
https://www.wildberries.ru/catalog/<nmId>/feedbacks?imtId=<imtId>&size=<size>
```

Можно открыть и просто `/catalog/<nmId>/feedbacks`.

### Сортировка

Сортировка задаётся **только через UI**, URL-параметр `sort` на странице отзывов не работает.

1. Открыть страницу отзывов.
2. Нажать чип `[data-testid="feedbacks-sorting-chip"]` (текст «Новые»).
3. В меню выбрать:

| UI | data-testid |
|---|---|
| Новые | `feedbacks-sorting-option-date-desc` |
| Старые | `feedbacks-sorting-option-date-asc` |
| С высокой оценкой | `feedbacks-sorting-option-valuation-desc` |
| **С низкой оценкой** | `feedbacks-sorting-option-valuation-asc` |

```js
() => {
  document.querySelector('[data-testid="feedbacks-sorting-chip"]').click();
  return 'opened';
}
```

Через 1 с:

```js
() => {
  const e = document.querySelector('[data-testid="feedbacks-sorting-option-valuation-asc"]');
  if (!e) return 'not found';
  e.click();
  return 'clicked';
}
```

### Извлечение отзывов

Карточка отзыва — `[data-testid="feedbacks-list-item"]`.

Звёзды — `span[class*="stars-line"]`, класс `star1`…`star5`.

```js
() => {
  return [...document.querySelectorAll('[data-testid="feedbacks-list-item"]')].map(e => {
    const st = e.querySelector('[class*="stars-line"]');
    const stars = st ? +st.className.match(/star(\d)/)[1] : 0;
    const txt = e.innerText.replace(/[\s\u00a0]+/g, ' ').trim();
    return { stars, text: txt.slice(0, 400) };
  });
}
```

### Подсчёт распределения

Wildberries **не показывает** публичную гистограмму оценок (в отличие от Ozon). Но при сортировке «С низкой оценкой» все 1★ идут первыми. Поэтому:

1. Открыть отзывы, включить `valuation-asc`.
2. Считать звёзды на загруженных карточках.
3. Позиция первого отзыва с 2★ = **точное число 1★** (при сортировке по возрастанию).

Пример:

```js
() => {
  const els = [...document.querySelectorAll('[data-testid="feedbacks-list-item"]')];
  const cnt = {};
  els.forEach(e => {
    const st = e.querySelector('[class*="stars-line"]');
    const k = st ? st.className.match(/star(\d)/)[1] : '?';
    cnt[k] = (cnt[k] || 0) + 1;
  });
  return { total: els.length, cnt };
}
```

Если в первых 30 отзывах все 1★, прокрутите ещё:

```text
scroll bottom
wait 2000
scroll bottom
wait 2000
```

За один подгруз добавляется ~30 отзывов.

> Важно: отзывы агрегированы по всем вариантам карточки (120/128/240/256/512 ГБ и т.д.). Негатив по 256 ГБ не обязательно относится к 128 ГБ.

### Фильтры отзывов

- `[data-testid="feedbacks-filter-with-photo"]` — только с фото.
- `[data-testid="feedbacks-filter-with-video"]` — только с видео.
- Чипы «Внешний вид», «Качество», «Удобно пользоваться» — тематические фильтры.

---

## 8. Алгоритм выбора оптимального варианта

### Шаг 1. Собрать данные

Для каждого кандидата:

- `price` — цена с WB Кошельком (или обычная, если подписи нет).
- `old` — цена без кошелька / старая.
- `delivery` — «Послезавтра» / «6 декабря» / «С 17 декабря».
- `rating` — рейтинг.
- `reviews` — число оценок.
- `oneStar` — число 1★ (из сортировки `valuation-asc`).
- `oneStarRate = oneStar / reviews`.
- `seller`, `sellerHref`, рейтинг продавца, продано, % выкупа.
- `warranty` — из характеристик.

### Шаг 2. Оценка риска

```text
risk_cost = oneStarRate × L
L ≈ 500–1500 ₽ — стоимость последствий брака/возврата/потери данных
```

Для малых выборок используйте верхнюю границу (Wilson), иначе 2–3 отзыва дадут статистически слабую оценку.

### Шаг 3. Оценка скорости

Пусть `v` — сколько рублей вы готовы отдать за экономию одного дня ожидания.

```text
speed_cost = v × days
```

`days` считайте от текущей даты: «Послезавтра» ≈ 2 дня, «6 декабря» — по календарю, «С 17 декабря» — долго.

### Шаг 4. Итоговый балл

```text
score = price + risk_cost + speed_cost
```

Выбирайте минимальный `score`.

Практические пороги:

- Если разница в цене меньше `v × Δдней` — берите более быстрый вариант.
- Если больше — берите более дешёвый.
- Если вариант дороже **и** медленнее — он доминируется, не берите.

### Шаг 5. Дополнительные фильтры

- Продавец `WILDBERRIES` — простой возврат, но не официальный магазин бренда.
- «официальный магазин» + рейтинг ≥ 4.7 + продано ≥ 50 000 — плюс.
- Гарантия ≥ 3 лет — плюс.
- Для накопителей: проверять реальный объём, SMART, битые сектора после получения.

---

## 9. Подводные камни

1. **`priceU` — копейки и `;`.** `priceU=200000;300000` = 2 000–3 000 ₽. `priceU=2000,3000` даёт NaN.
2. **`sort=rating` / `sort=new` не работают.** Нужны `sort=rate` и `sort=newly`.
3. **`page=N` не переключает выдачу.** Используйте прокрутку.
4. **Фильтры в модальном окне не всегда обновляют URL**, но прямой URL с `f<ID>=<value>` работает.
5. **ID фильтров категорийные.** `f210329`, `xsubject=5320` — для SSD; для других категорий ищите свои ID.
6. **Отзывы агрегированы по вариантам.** 1★ по 256 ГБ не равен 1★ по 128 ГБ.
7. **Рейтинг карточки — общий.** Высокий рейтинг при 8 000 отзывах всё равно может скрывать 1★ (DOA, подмена объёма, отказ в возврате).
8. **Продвигаемые карточки могут не соответствовать фильтру.** В выдаче бывают рекламные/спонсорские позиции; проверяйте заголовок и объём.
9. **Цена с WB Кошельком ≠ обычная цена.** Если WB Кошелек есть всегда, сравнивайте по цене с кошельком (`ins`), а `del` используйте только как справочную.
10. **«128 ГБ» ≠ 119 ГиБ.** Windows показывает GiB, это норма.
11. **Продавец может быть не брендом.** «Target» может продавать сторонний магазин `START-Premium`; смотрите `seller`.
12. **Оверлеи и антибот.** Делайте паузы 2–4 с; не долбите запросами.

---

## 10. Пример: SSD 128 ГБ (03.12.2026, Саратов)

Запрос:

```text
https://www.wildberries.ru/catalog/0/search.aspx?search=ssd+128gb&f210329=210335&xsubject=5320&fdlvr=82&sort=priceup
```

`fdlvr=82` — «До 3 дней». После прокрутки — 120 карточек.

Кандидаты (только 2.5″ SATA, строго 128 ГБ):

| Модель | Цена | Доставка | Рейтинг/отзывы | 1★ | Продавец | Гарантия |
|---|---:|---|---|---:|---|---|
| Colorful SL300 128GB | 1 832 ₽ | Послезавтра | 4,8 / 682 | 21 (3,1%) | WILDBERRIES | 3 года |
| Kingspec P3-128 | 2 076 ₽ | Послезавтра | 4,8 / 420 | 16 (3,8%) | WILDBERRIES | 3 года |
| Target TS10-128GB | 2 106 ₽ | Послезавтра | 4,9 / 724 | 91 (12,6%) | START-Premium 4,8 | 1 год |
| Patriot P210 128GB | 2 289 ₽ | Послезавтра | 4,9 / 180 | 5 (2,8%) | WILDBERRIES | 3 года |
| QOPP 128GB | 2 334 ₽ | Послезавтра | 4,8 / 8 798 | 79 (0,9%) | QOPP offic. 4,8 | 5 лет |

Вывод:

- **Максимальная надёжность — QOPP 2 334 ₽**: официальный магазин, 5 лет гарантии, 8 798 отзывов, 0,9% 1★.
- **Бюджет — Colorful 1 832 ₽**: дешевле на ~500 ₽, продаёт сам WB, 3 года гарантии, но 3,1% 1★.
- **Компромисс — Patriot P210 2 289 ₽**: 2,8% 1★, 3 года, продавец WB.
- **Target дешевле Kingspec, но риск высокий**: 12,6% 1★, гарантия 1 год, сторонний продавец — избегать.

При `L = 1 000 ₽` и одинаковой доставке:

```text
Colorful: 1832 + 31  = 1863
Kingspec: 2076 + 38  = 2114
Patriot:  2289 + 28  = 2317
QOPP:     2334 + 9   = 2343
Target:   2106 + 126 = 2232
```

Итог: **Colorful** — лучший по цене/риску, **QOPP** — лучший по сервису и гарантии. Target не брать.

---

## 11. Готовые рецепты

### Найти дешёвые товары

```text
goto "https://www.wildberries.ru/catalog/0/search.aspx?search=<запрос>&sort=priceup"
wait 4000
scroll bottom
wait 2500
scroll bottom
wait 2500
eval "<сниппет из §4>"
```

### Найти быстрые товары

```text
goto "https://www.wildberries.ru/catalog/0/search.aspx?search=<запрос>&fdlvr=82&sort=priceup"
```

Или `sort=dlvrtime` — «Быстрее».

### Применить фильтр по характеристике

1. Открыть поиск.
2. Нажать «Все фильтры».
3. Кликнуть значение.
4. Прочитать `requests --filter "resultset=filters"` — получить `f<ID>=<value>`.
5. Сохранить URL для повторного использования.

### Сравнить продавцов одной модели

1. Найти модель в поиске.
2. Открыть карточку.
3. Смотреть `seller` и `sellerHref`.
4. Открыть `/seller/<id>` — рейтинг, продано, % выкупа.
5. Если у модели несколько карточек — сравнить их отдельно.

### Прочитать негатив

```text
goto "https://www.wildberries.ru/catalog/<nmId>/feedbacks?imtId=<imtId>&size=<size>"
wait 4000
eval "() => { document.querySelector('[data-testid=\"feedbacks-sorting-chip\"]').click(); return 'opened'; }"
wait 1000
eval "() => { document.querySelector('[data-testid=\"feedbacks-sorting-option-valuation-asc\"]').click(); return 'clicked'; }"
wait 2500
eval "<сниппет из §7>"
```

Прокручивайте, пока не увидите 2★, — так посчитаете число 1★.

---

## 12. Мини-справочник селекторов

| Что | Селектор/признак |
|---|---|
| Карточки поиска | `div[class^="catalogCard--"]` |
| Ссылка на товар | `a[data-testid="product-card-link"]` |
| Заголовок | `h2` внутри карточки |
| Текущая цена | `ins[data-testid="product-card-current-price"]` |
| Старая цена | `del` |
| «с WB Кошельком» | текст карточки (нормализуйте NBSP) |
| Рейтинг в карточке | `[data-testid="catalogCardRating"]` |
| Отзывы в карточке | `[data-testid="catalogCardCommentCount"]` |
| Доставка в карточке | последняя `a[href*="/lk/basket"]` |
| Бейджи | `.mo-badge__text` |
| «Осталось N шт» | `span[class*="thermometerText"]` |
| Карточка товара | `/catalog/<nmId>/detail.aspx` |
| Цена на карточке | `[data-testid="product-price-wallet"]` |
| Старая цена на карточке | `[class*="priceBlockOldPrice"]` |
| Рейтинг/отзывы | `[data-testid="product-line-rating"]`, `[data-testid="product-header-reviews"]` |
| Продавец | `[data-testid="product-seller-link"]` |
| Доставка | `[class*="productPageDelivery"]` |
| Характеристики | `tr[data-testid="product-characteristic-row"]` |
| Страница продавца | `/seller/<id>` |
| Отзывы | `/catalog/<nmId>/feedbacks?imtId=...&size=...` |
| Карточка отзыва | `[data-testid="feedbacks-list-item"]` |
| Звёзды отзыва | `[class*="stars-line"]` → `star1`…`star5` |
| Чип сортировки | `[data-testid="feedbacks-sorting-chip"]` |
| Сортировка по низкой оценке | `[data-testid="feedbacks-sorting-option-valuation-asc"]` |
| Фильтр «С фото» | `[data-testid="feedbacks-filter-with-photo"]` |
| Фильтр «С видео» | `[data-testid="feedbacks-filter-with-video"]` |

---

## 13. Ограничения и безопасность

- Не изменяйте данные пользователя (корзину, избранное) без явного запроса.
- Не оформляйте заказ и не оплачивайте без подтверждения.
- Не пытайтесь обходить антибот-защиту; используйте обычные паузы.
- Цены и наличие меняются — фиксируйте дату проверки.
- Wildberries не показывает публичную гистограмму оценок; распределение считается только по сортировке и прокрутке.

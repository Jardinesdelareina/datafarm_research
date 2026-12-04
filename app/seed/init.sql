select 'create database exchange'
where not exists (select from pg_database where datname = 'exchange')\gexec

\c exchange

create extension if not exists pg_stat_statements;



create schema if not exists expr;
create schema if not exists extr;


create table if not exists expr.users
(
    u_id bigint generated always as identity primary key,
    phone varchar(11) unique not null,

    created_at timestamptz not null default now(),
    updated_at timestamptz,
    deleted_at timestamptz,

    constraint chk_phone_format check (phone ~ '^89[0-9]{9}$')
);


create table if not exists extr.stocks 
(
    stock_code varchar primary key,
    stock_name text not null,
    last_price numeric(10, 2) not null default 0,

    created_at timestamptz not null default now(),
    updated_at timestamptz,
    deleted_at timestamptz
);

insert into extr.stocks (stock_code, stock_name) values
    ('RUPG', 'Условная единица'),
    ('AAA', 'Alpha Aerospace'),
    ('BBB', 'Beta Bancorp'),
    ('CCC', 'Cygnus Cybernetics'),
    ('DDD', 'Delta Dynamics'),
    ('EEE', 'Epsilon Energy'),
    ('FFF', 'Falcon Financial'),
    ('GGG', 'Gemini Genomics'),
    ('HHH', 'Helios Healthcare'),
    ('III', 'Infinity Industrials'),
    ('JJJ', 'Jupiter Logistics')
on conflict (stock_code) do nothing;


create table if not exists expr.portfolio
(
    p_id bigint generated always as identity primary key,
    u_id bigint references expr.users(u_id),
    stock_code varchar references extr.stocks(stock_code),
    amount int default 0,

    created_at timestamptz not null default now(),
    updated_at timestamptz,
    deleted_at timestamptz
);


drop procedure if exists expr.create_user(int);
create or replace procedure expr.create_user(p_count int) as
$$
declare
    v_phone  text;
    v_u_id   bigint;
    v_amount int;
begin
    if p_count is null or p_count <= 0 then
        raise exception 'Количество пользователей должно быть положительным, получено: %', p_count;
    end if;

    for i in 1..p_count loop
        loop
            v_phone := '89' || lpad((random() * 1000000000)::bigint::text, 9, '0');
            exit when not exists (select 1 from expr.users where phone = v_phone);
        end loop;

        insert into expr.users(phone)
        values (v_phone)
        returning u_id into v_u_id;

        v_amount := 10000 + floor(random() * (1000000 - 10000 + 1))::int;

        insert into expr.portfolio(u_id, stock_code, amount)
        values (v_u_id, 'RUPG', v_amount);
    end loop;
end
$$ language plpgsql;


create table if not exists extr.orders
(
    o_id bigint generated always as identity primary key,
    u_id bigint references expr.users(u_id),
    stock_code varchar references extr.stocks(stock_code),
    side varchar check (side in ('BUY', 'SELL')) not null,
    price numeric(10, 2) not null,
    qty int check (qty > 0) not null,
    filled_qty int default 0,
    order_status text check (order_status in ('new', 'partial', 'filled', 'canceled')),

    created_at timestamptz not null default now(),
    updated_at timestamptz,
    deleted_at timestamptz
);


create table if not exists extr.deals
(
    d_id bigint generated always as identity primary key,
    stock_code varchar references extr.stocks(stock_code),
    buy_o_id bigint references extr.orders(o_id),
    sell_o_id bigint references extr.orders(o_id),
    price numeric(10, 2) not null,
    qty int check (qty > 0) not null,

    created_at timestamptz not null default now(),
    updated_at timestamptz,
    deleted_at timestamptz
);


drop routine if exists extr.fn_best_bid;
create or replace function extr.fn_best_bid(p_stock_code varchar)
returns numeric language sql stable as $$
    select o.price
    from extr.orders o
    where o.stock_code = p_stock_code
        and o.side = 'BUY'
        and o.order_status in ('new', 'partial')
        and o.filled_qty < o.qty
    order by o.price desc, o.created_at asc
    limit 1;
$$;

drop routine if exists extr.fn_best_ask;
create or replace function extr.fn_best_ask(p_stock_code varchar)
returns numeric language sql stable as $$
    select o.price
    from extr.orders o
    where o.stock_code = p_stock_code
        and o.side = 'SELL'
        and o.order_status in ('new', 'partial')
        and o.filled_qty < o.qty
    order by o.price asc, o.created_at asc
    limit 1;
$$;


drop routine if exists extr.fn_mid_price;
create or replace function extr.fn_mid_price(p_stock_code varchar)
returns numeric language sql stable as $$
    select (extr.fn_best_bid(p_stock_code) + extr.fn_best_ask(p_stock_code)) / 2;
$$;

drop routine if exists extr.fn_spread;
create or replace function extr.fn_spread(p_stock_code varchar)
returns numeric language sql stable as $$
    select extr.fn_best_ask(p_stock_code) - extr.fn_best_bid(p_stock_code);
$$;


drop routine if exists extr.fn_order_book;
create or replace function extr.fn_order_book(p_stock_code varchar)
returns table(side text, price numeric, total_qty numeric)
language sql stable as $$
    select o.side, o.price, sum(o.qty - o.filled_qty) as total_qty
    from extr.orders o
    where o.stock_code = p_stock_code
      and o.order_status in ('new', 'partial')
      and o.filled_qty < o.qty
    group by o.side, o.price
    order by o.side desc, o.price asc;
$$;


drop procedure if exists extr.pr_match_orders;
create or replace procedure extr.pr_match_orders(p_stock_code varchar)
language plpgsql as $$
declare
    v_buy        extr.orders%rowtype;
    v_sell       extr.orders%rowtype;
    v_qty        int;
    v_price      numeric(10,2);
    v_buyer_id   bigint;
    v_seller_id  bigint;
begin
    if not exists (select 1 from extr.stocks where stock_code = p_stock_code) then
        raise exception 'Тикер % не найден', p_stock_code;
    end if;

    loop
        select * into v_buy
        from extr.orders
        where stock_code = p_stock_code
          and side = 'BUY'
          and order_status in ('new','partial')
          and filled_qty < qty
        order by price desc, created_at asc
        limit 1
        for update skip locked;

        select * into v_sell
        from extr.orders
        where stock_code = p_stock_code
          and side = 'SELL'
          and order_status in ('new','partial')
          and filled_qty < qty
        order by price asc, created_at asc
        limit 1
        for update skip locked;

        exit when v_buy.o_id is null or v_sell.o_id is null;
        exit when v_buy.price < v_sell.price;

        v_qty := least(
			v_buy.qty - v_buy.filled_qty,
			v_sell.qty - v_sell.filled_qty
		);
        v_price := v_sell.price;
        v_buyer_id := v_buy.u_id;
        v_seller_id := v_sell.u_id;

        insert into extr.deals (stock_code, buy_o_id, sell_o_id, price, qty)
        values (p_stock_code, v_buy.o_id, v_sell.o_id, v_price, v_qty);

        update extr.orders
        set 
			filled_qty = filled_qty + v_qty,
            order_status = case
                when filled_qty + v_qty >= qty then 'filled'
                else 'partial'
            end
        where o_id in (v_buy.o_id, v_sell.o_id);

        update expr.portfolio
        set amount = amount - v_price * v_qty
        where u_id = v_buyer_id and stock_code = 'RUPG';

        update expr.portfolio
        set amount = amount + v_qty
        where u_id = v_buyer_id and stock_code = p_stock_code;

        update expr.portfolio
        set amount = amount + v_price * v_qty
        where u_id = v_seller_id and stock_code = 'RUPG';

        update expr.portfolio
        set amount = amount - v_qty
        where u_id = v_seller_id and stock_code = p_stock_code;

        update extr.stocks set last_price = v_price where stock_code = p_stock_code;
    end loop;
end;
$$;


drop procedure if exists extr.pr_create_order;
create or replace procedure extr.pr_create_order(
    p_u_id       bigint,
    p_stock_code varchar,
    p_side       text,
    p_price      numeric,
    p_qty        int
)
language plpgsql as $$
begin
    if p_side not in ('BUY','SELL') then
        raise exception 'Тип ордера может быть только BUY или SELL';
    end if;
    if p_price <= 0 or p_qty <= 0 then
        raise exception 'Цена и объем должны быть больше 0';
    end if;

    insert into extr.orders (u_id, stock_code, side, price, qty, filled_qty, order_status)
    values (p_u_id, p_stock_code, p_side, p_price, p_qty, 0, 'new');

    call extr.pr_match_orders(p_stock_code);
end;
$$;



drop procedure if exists extr.pr_generate_orders;
create or replace procedure extr.pr_generate_orders(
    p_count     int,
    p_qty_max   int default 100
)
language plpgsql as $$
declare
    c_spread   constant numeric := 0.05;
    v_u_id     bigint;
    v_stock    varchar;
    v_last     numeric;
    v_side     text;
    v_price    numeric;
    v_qty      int;
    v_tickers  text[];
    r          record;
begin
    select array_agg(stock_code) into v_tickers from extr.stocks;
    if v_tickers is null then
        raise exception 'Отсутствуют тикеры';
    end if;

    for i in 1..p_count loop
        select u_id into v_u_id from expr.users order by random() limit 1;
        v_stock := v_tickers[floor(random() * array_length(v_tickers,1))::int + 1];
        select last_price into v_last from extr.stocks where stock_code = v_stock;
        if v_last is null or v_last = 0 then
            v_last := 100;
        end if;
        v_side := case when random() < 0.5 then 'BUY' else 'SELL' end;

        if random() < 0.2 then
            v_price := case
                when v_side = 'BUY' then round(v_last * (1 + c_spread * 3), 2)
                else round(v_last * (1 - c_spread * 3), 2)
            end;
        else
            v_price := round((v_last * (1 + (random() - 0.5) * 2 * c_spread))::numeric, 2);
        end if;

        v_qty := 1 + floor(random() * p_qty_max)::int;

        insert into extr.orders (u_id, stock_code, side, price, qty, filled_qty, order_status)
        values (v_u_id, v_stock, v_side, v_price, v_qty, 0, 'new');
    end loop;

    for r in select unnest(v_tickers) as stock_code loop
        call extr.pr_match_orders(r.stock_code);
    end loop;
end;
$$;
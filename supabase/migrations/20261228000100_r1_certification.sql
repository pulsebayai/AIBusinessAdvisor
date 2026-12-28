-- R1 certification (04a spec "Certification"): the accountant approved version 1 of the 35 figures, the health ratings, the
-- action cards and the insights on 28 Dec 2026 (reference CA-1; the name stays out of this public repository).
-- Each row is added only while the stored text is the text that was reviewed (definition_sha, from packages/metrics/*.lock.json);
-- anything else stops the migration, so a rule changed since the review cannot be certified by accident.
do $$
declare
  v_ref constant text := 'CA-1';
  v_on constant date := date '2026-12-28';
  v_n int;
begin
  insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)
  select d.code, d.version, 'certified', v_ref, v_on
    from metrics.metric_definition d
    join (values
      ('cash_bank_balance', 1, '04062f211aa8be386ca90e1f9c5dc0fde05a2ddf8f5adbc3980e986001f29149'),
      ('cogs_90d', 1, 'd1b98cbc082efcab685baed6940c9af52b53473d0a0fab47016c67585a221b5c'),
      ('cogs_mtd', 1, '58b89002f3a9bf338accd8b193366c5b945880af936d733c58aee24ffc761849'),
      ('customer_advances', 1, 'b363c5bce7db28faf7fb090a0024a95577b3b6e4522807c6a86f526c873e955c'),
      ('days_to_pay', 1, '7dfb630ce840b6607e73c78593584052d1d27f22ea554fcfa61b7609585615c2'),
      ('debtor_days', 1, '42514a19cb0b7274e73e8278dd5b109c541654a997a4c126511a624382f3a7b8'),
      ('expenses_mtd', 1, '9cb39d17f0647fc3389ce75d88ef1d0beeebdb444bf95c7a2a6b76cc04831826'),
      ('gross_margin_pct_90d', 1, 'fa6831cca845075c702a67494d28c46052138640636b94d9b3861c446d044d20'),
      ('gross_margin_pct_mtd', 1, '5927b285f1080f9702b8465543501facb804462e726df0bb5f275baf3d25ea6c'),
      ('gross_profit_90d', 1, 'a3cf6d340a3eddbb895d69738d96d0b4b9f03f0061dc5cd258c070a64cd28f05'),
      ('gross_profit_mtd', 1, '955e0b0a9eba9d2bb14a3f31bbb424238ff138519bac4bba215cb4741d55d4dc'),
      ('money_in_30d', 1, 'bcbdecd5956412604ecf18dbe1e4fe14976d868e6e5f726bb2e4aba8af705147'),
      ('money_in_mtd', 1, '895c9658fed1b4258942452b9fe286512744b4eb39513dd5b4777d7f5889c4aa'),
      ('money_out_30d', 1, '98b986046eb77a3024bf08f03274f310d73c9ea65a915568ea7e1da5d0b9c167'),
      ('money_out_mtd', 1, '946549ecbb355db86d5f7509330b5b6e17796d04ae4741ead2bce440fc12a701'),
      ('net_purchases_90d', 1, '107296a12439310ee1152899be19b6408561524e063b6ce0b67b1de50378c0c4'),
      ('net_purchases_mtd', 1, '5fe4ea34d129d41c53bf715c46392eaceb5955c6271904cef52aa61a8ee9771f'),
      ('net_sales_90d', 1, '8ca6ffe37b9dd2a5f77ceb6c78e3c279b0a6c4c4b31f0cf9e007716d67c4596a'),
      ('net_sales_mtd', 1, '200c21e86400f7a54f3ab57e8973457a158384cfd05bec515f9e15dda50480d4'),
      ('overdue_receivables', 1, '7bf6bb8a66f78245f781b9e712e25de56112bc05f347b095cd9e94dfd15c0ad1'),
      ('payables', 1, 'e68375774e87689dbe4a7eedecd27a80f3b499324a64675373d79c101760f2ba'),
      ('payables_due_7d', 1, 'b136dcd2adfcfa361d1f583803e62078d7dbeb8210b82d6705db9b66f769bb28'),
      ('payables_no_due_date', 1, '242f23a4e4ee1efc174c4b1cde0782b147b94b3cee2b88e6a8cb10e26c2d931b'),
      ('payables_overdue', 1, 'dc30b31c267845299afed2b69c2a3bb44c031d0f6abb28231bee21bb82d0ddd2'),
      ('payables_unmatched', 1, '4b42027b35a8606ddf86b64e94d713d7b366b0a5b5fc903230e37a50ece419d1'),
      ('possible_duplicates', 1, '4f50049c9e73990400a47bb28df7950e8b6873c091d58f12d4ed0c710547d485'),
      ('receivables', 1, '4187d8d942062993154b66295f28134762631f523ff9c9e59f7de3ffa801a8e3'),
      ('receivables_ageing', 1, 'd8c1ced835d717738bec9b93a52b76cc55a19f392db808bd88f607673553fbed'),
      ('stock_days', 1, 'd553b41b98a5246d9b025f9d7c4488ea266b79e037dd2bd805fdfe1b1d8aad8a'),
      ('stock_over_90d', 1, 'ddefc157f8ba89c471426ec8274f6494cd4691b66e378c4006a135fbe3f6387b'),
      ('stock_unsold_90d', 1, 'fa84ea9b11aa97445a30880f55439118063af2a7d9ac99482830de468128fc8b'),
      ('stock_value', 1, 'd3afe9cc7b70149b023267b8c5980ac003661d4a2f5014c4fc066d7366c0c539'),
      ('supplier_advances', 1, '216bf4d96c915296482ec174c8440d20c28d613cbebef893cfc6d7a6a4593dd5'),
      ('top3_customer_share_pct', 1, '7dc20a7670bb084ce1642d537ba6e35bf82e9cfb649e1825a55b9b4c8cc99bf5'),
      ('top_supplier_share_pct', 1, '69b3c15ce855902d5b032861405a269f6799bf776a346630f4b77fa674cd9be3')) r(code, version, sha)
      on r.code = d.code and r.version = d.version and r.sha = d.definition_sha
   where d.is_current;
  get diagnostics v_n = row_count;
  if v_n <> 35 then
    raise exception 'certification stopped: % of 35 figures match the reviewed text', v_n;
  end if;

  insert into metrics.health_certification (version, level, approved_by_ref, approved_on)
  select m.version, 'certified', v_ref, v_on from metrics.health_method m
   where m.version = 1 and m.is_current and m.definition_sha = 'abcddba4271410a52ee82e8597b7145c3320dfb5e795e2a6ffae7bc8261fa990';
  get diagnostics v_n = row_count;
  if v_n <> 1 then
    raise exception 'certification stopped: the health rules do not match the reviewed text';
  end if;

  insert into metrics.action_certification (version, level, approved_by_ref, approved_on)
  select m.version, 'certified', v_ref, v_on from metrics.action_method m
   where m.version = 1 and m.is_current and m.definition_sha = 'ad44e27e7cedf858014922f7a0f7090bebe5355f31e38c13d66dfe9c78c0af88';
  get diagnostics v_n = row_count;
  if v_n <> 1 then
    raise exception 'certification stopped: the action rules do not match the reviewed text';
  end if;

  insert into metrics.insight_certification (version, level, approved_by_ref, approved_on)
  select m.version, 'certified', v_ref, v_on from metrics.insight_method m
   where m.version = 1 and m.is_current and m.definition_sha = 'e1b17ad99815f19c61dad96bd69cc69d42f11ddf1f20ef83ba0b808b1941e0d0';
  get diagnostics v_n = row_count;
  if v_n <> 1 then
    raise exception 'certification stopped: the insight rules do not match the reviewed text';
  end if;
end $$;

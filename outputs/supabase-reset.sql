-- Petzio · reset dos dados operacionais
-- Mantém as contas de login e as lojas cadastradas.
delete from public.fechamentos_caixa;
delete from public.contagens_estoque;
delete from public.contas_pagar;
delete from public.custos_fixos;

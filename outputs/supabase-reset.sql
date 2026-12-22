-- Petzio · reset total dos dados operacionais
-- Mantém contas de login e lojas.
truncate table public.fechamentos_caixa, public.contagens_estoque, public.contas_pagar, public.custos_fixos restart identity cascade;

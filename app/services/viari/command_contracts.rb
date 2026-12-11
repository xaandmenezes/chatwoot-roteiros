module Viari::CommandContracts
  READS = {
    'resumo_comercial' => [], 'capacidades' => [], 'catalogo' => [], 'parceiros' => [:busca, :incluirInativos],
    'cliente_detalhe' => [], 'orcamento' => [:orcamentoId], 'orcamento_texto' => [:orcamentoId],
    'reserva_agendas_remarcacao' => [:reservaId], 'reserva' => [:reservaId], 'os' => [:grupoId],
    'agendas' => [:produtoId, :dataInicio, :dataFim], 'tarifas' => [:produtoId, :grupoTarifaId, :data]
  }.freeze
  CUSTOMER = [
    :nome, :telefone, :email, :documento, :nacionalidade, :hotelHospedado,
    :dataChegada, :dataPartida, :observacoes, :canalAquisicaoId
  ].freeze
  PARTNER = [:nome, :tipo, :contato, :telefone, :email, :comissaoPercent, :observacoes].freeze
  QUOTE = [
    :canalVendaId, :periodoInicio, :periodoFim, :dataValidade, :percentualSinal, :descontoManual,
    :obsInternas, :msgCliente, :confirmarDuplicacao,
    { itens: [:produtoId, :agendaId, :qtdAdt, :qtdChd, :qtdInf, :qtdSen, :qtdFree, { itensSelecionados: [] }] }
  ].freeze
  PASSENGER = [:nome, :tipoPax, :idade, :documento, :necessidadeEspecial, :observacao].freeze
  EDIT_QUOTE = [
    :operacao, :revisao, :itemId, :produtoId, :dataDesejada, :agendaId, :horarioDesejado, :localEmbarqueId,
    :qtdAdt, :qtdChd, :qtdInf, :qtdSen, :qtdFree, :cupomCodigo, :observacoes, { itensSelecionados: [] }
  ].freeze
  PAYMENT = [:valor, :metodo, :tipoPagamento, :recebedorTipo, :parceiroId, :parcelas, :data, :contaBancariaId].freeze
  COMMANDS = {
    'cliente_criar' => CUSTOMER, 'cliente_editar' => CUSTOMER, 'parceiro_criar' => PARTNER,
    'parceiro_editar' => PARTNER + [:parceiroId], 'parceiro_ativar' => [:parceiroId, :ativo], 'orcamento_criar' => QUOTE,
    'orcamento_editar' => QUOTE + EDIT_QUOTE + PASSENGER + [:passageiroId],
    'orcamento_enviar' => [:revisao], 'orcamento_aprovar' => [:revisao, :confirmado],
    'orcamento_recusar' => [:revisao, :motivo], 'orcamento_cancelar' => [:revisao],
    'orcamento_converter' => [:revisao, :canalVendaId, :observacoes, { locaisEmbarque: {} }],
    'pagamento_previa' => PAYMENT, 'pagamento_registrar' => PAYMENT,
    'os_passageiro_adicionar' => PASSENGER, 'reserva_passageiro_adicionar' => PASSENGER,
    'reserva_passageiro_atribuir' => [:passageiroId], 'reserva_passageiro_desatribuir' => [:passageiroId],
    'reserva_passageiro_editar' => PASSENGER + [:passageiroId], 'reserva_passageiro_remover' => [:passageiroId],
    'reserva_editar' => [
      :agendaId, :agendaOriginalId, :qtdAdt, :qtdChd, :qtdInf, :qtdSen, :qtdFree, :localEmbarqueId, :observacoes,
      { cancelamentoParcial: [:versao, :valor, :motivo, :confirmarAcimaReferencia] }
    ],
    'reserva_cancelamento_parcial_previa' => [:qtdAdt, :qtdChd, :qtdInf, :qtdSen, :qtdFree],
    'reserva_cancelamento_previa' => [],
    'reserva_cancelar' => [:motivo, :reterPagamento, :valorRetidoEsperado, :valorRetido],
    'pagamento_dados_edicao' => [:pagamentoId], 'pagamento_estorno_previa' => [:pagamentoId],
    'pagamento_editar' => PAYMENT + [:pagamentoId, :versao, :contaBancariaAlterada, :gatewayRef],
    'pagamento_estornar' => [:pagamentoId, :valor, :valorDisponivelEsperado]
  }.freeze

  UNBOUND_READS = %w[capacidades catalogo parceiros tarifas agendas].freeze
  UNBOUND_COMMANDS = %w[cliente_criar parceiro_criar parceiro_editar parceiro_ativar].freeze
  SPECIAL_READS = %w[contexto capacidades cliente_buscar].freeze
  DATE_SYNC_COMMANDS = %w[cliente_criar cliente_editar orcamento_criar].freeze
end

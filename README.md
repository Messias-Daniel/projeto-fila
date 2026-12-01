# Atividade individual 2: Mensageria

**Infraestrutura de Software · ADS · CESAR School · 2026.2**

Nesta atividade, usei o ElasticMQ para simular uma fila compatível com o Amazon SQS. O produtor envia pedidos e os consumidores recebem as mensagens e processam as guias de transporte do exemplo Rota Vital.

## Ambiente utilizado

Escolhi o **Caminho A (ElasticMQ local)**. Como não tinha Python nem AWS CLI instalados na máquina, preparei um container Docker com Python 3.12, `boto3` e AWS CLI (configuração no `Dockerfile`). Os containers se comunicam pela rede Docker `mq`.

No código, fiz duas adaptações em relação ao exemplo da atividade:
- O endereço da fila pode ser configurado pela variável `SQS_ENDPOINT`.
- O consumidor também mostra o hostname do container. Isso ajuda a identificar qual consumidor recebeu cada mensagem, já que o PID dentro de cada container é 1.

## Como executar

É necessário ter Docker instalado. No Windows, os comandos abaixo podem ser executados pelo Git Bash.

### 1. Criar a rede e iniciar o ElasticMQ

```bash
docker network create mq
docker run -d --rm --name elasticmq --network mq -p 9324:9324 softwaremill/elasticmq-native
```

### 2. Construir a imagem de execução

```bash
docker build -t mensageria .
```

Defina as variáveis usadas nos comandos seguintes. As credenciais são fictícias, pois o ElasticMQ aceita valores arbitrários:

```bash
E="-e SQS_ENDPOINT=http://elasticmq:9324 -e AWS_ACCESS_KEY_ID=x -e AWS_SECRET_ACCESS_KEY=x -e AWS_DEFAULT_REGION=us-east-1"
```

### 3. Criar a fila

A fila `guias` foi criada com visibility timeout de 15 segundos:

```bash
docker run --rm --network mq $E mensageria \
  aws sqs create-queue --queue-name guias --attributes VisibilityTimeout=15 \
  --endpoint-url http://elasticmq:9324
```

### 4. Testar com um consumidor

Em um terminal, iniciar o consumidor:

```bash
docker run --rm -it --name c1 --hostname c1 --network mq $E mensageria python consumidor.py
```

Em outro terminal, executar o produtor:

```bash
docker run --rm --network mq $E mensageria python produtor.py
```

O produtor envia 20 mensagens válidas e uma mensagem sem `requisicaoId`, que é usada para observar a reentrega.

### 5. Testar com dois consumidores

Para fazer uma nova rodada, pare os containers dos consumidores e limpe a fila:

```bash
docker run --rm --network mq $E mensageria aws sqs purge-queue \
  --queue-url http://elasticmq:9324/000000000000/guias \
  --endpoint-url http://elasticmq:9324
```

Abra dois terminais, iniciando um consumidor em cada:

```bash
docker run --rm -it --name consumidorA --hostname consumidorA --network mq $E mensageria python consumidor.py
```

```bash
docker run --rm -it --name consumidorB --hostname consumidorB --network mq $E mensageria python consumidor.py
```

Depois, execute novamente o produtor:

```bash
docker run --rm --network mq $E mensageria python produtor.py
```

## Evidências

Os arquivos da pasta `evidencias/` registram os testes feitos:

| Arquivo | Registro |
|---|---|
| `01-criar-fila.txt` | Criação da fila e conferência do visibility timeout de 15 segundos |
| `02-produtor-1-consumidor.txt` | Saída do produtor na primeira rodada |
| `03-um-consumidor.txt` | Processamento das 20 mensagens válidas e reentrega da mensagem inválida |
| `04-produtor-2-consumidores.txt` | Saída do produtor na segunda rodada |
| `05-dois-consumidores.txt` | Logs dos dois consumidores durante o teste |

## Resultados dos testes

### Um consumidor

As 20 mensagens válidas foram processadas e as guias de R-001 até R-020 apareceram nos logs. A mensagem inválida não foi apagada, porque não tinha `requisicaoId`. Ela voltou a ser recebida após o visibility timeout, e o contador `ApproximateReceiveCount` aumentou a cada tentativa.

### Dois consumidores

Na segunda rodada, as mensagens válidas ficaram divididas entre os dois consumidores: o consumidor A recebeu as requisições ímpares e o consumidor B, as pares (10 mensagens para cada). Os logs mostram que os dois trabalharam ao mesmo tempo. A mensagem inválida também foi recebida alternadamente pelos consumidores e voltou após o timeout.

## Perguntas da atividade

### 1. Por que o consumidor só apaga a mensagem depois de processar? O que aconteceria se apagasse antes?

O consumidor apaga a mensagem depois que o processamento termina para indicar que conseguiu concluir o trabalho. Se acontecer algum erro antes disso, a mensagem pode voltar para a fila e ser processada novamente. Se ela fosse apagada antes e o consumidor falhasse, o pedido poderia ser perdido, sem gerar a guia.

### 2. Com dois consumidores, como as mensagens se dividiram? A ordem foi mantida? O que a documentação do SQS diz sobre ordem nas filas padrão?

No teste, a divisão ficou alternada: o A recebeu as mensagens ímpares e o B, as pares. Cada um processou sua sequência em ordem crescente, mas como os dois trabalham ao mesmo tempo, não há uma ordem geral garantida entre todas as mensagens. Nas filas Standard do SQS, a ordem é de melhor esforço, então pode haver mensagens entregues fora da ordem de envio. Para garantir ordem, existe a opção de fila FIFO.

### 3. A fila padrão garante entrega pelo menos uma vez, e a mesma mensagem pode chegar duas vezes. O que isso exige do consumidor? Como vocês o tornariam idempotente?

O consumidor precisa estar preparado para receber a mesma mensagem mais de uma vez sem gerar efeitos duplicados. Uma forma seria usar o `requisicaoId` como identificador único e conferir se a guia já foi criada antes de emitir outra. Essa verificação poderia ser feita no banco de dados, com uma restrição de unicidade para o identificador.

### 4. Expliquem o visibility timeout com o que viram na mensagem inválida. Para que serve uma DLQ?

Quando uma mensagem é recebida, ela fica invisível para outros consumidores durante o visibility timeout, que configurei em 15 segundos. Como a mensagem inválida gera erro e não é apagada, ela volta a ficar disponível depois desse período. Nos testes, o `ApproximateReceiveCount` aumentou conforme ela foi recebida novamente. Uma DLQ (Dead Letter Queue) serve para guardar mensagens que falharam várias vezes, evitando que continuem voltando indefinidamente para a fila principal e permitindo analisar o erro depois.

### 5. No Rota Vital, qual a diferença entre o hospital chamar a emissão de guia diretamente (síncrono) e passar por uma fila (assíncrono)? O que se ganha e o que se perde?

Na comunicação síncrona, o hospital chama o serviço que gera a guia e espera a resposta. Se o serviço estiver indisponível ou demorar, o hospital também pode ficar esperando ou ter a requisição com erro.

Com a fila, o hospital envia o pedido e pode seguir com outras tarefas enquanto o consumidor processa. Isso ajuda a lidar com picos de requisições, permite aumentar o número de consumidores e evita que uma falha momentânea no serviço de guias interrompa imediatamente o envio dos pedidos. Por outro lado, a guia não fica pronta necessariamente na hora, e é preciso lidar com reentregas, duplicidades, mensagens com erro e monitoramento da fila.

## Uso de IA

- **Ferramenta utilizada:** Claude Code (Anthropic).
- **Finalidade:** auxílio na configuração do ambiente Docker, execução dos testes, organização das evidências e elaboração inicial do README.
- **Validação:** os comandos foram executados e as saídas foram conferidas nos arquivos de evidência. Verifiquei o processamento das 20 mensagens válidas, a divisão entre os consumidores e a reentrega da mensagem inválida. As respostas conceituais também foram conferidas com a documentação do SQS.

# Atividade individual 2: Mensageria

*Infraestrutura de Software · ADS · CESAR School · 2026.2*

Fila compatível com o Amazon SQS (ElasticMQ), um produtor e dois consumidores que geram a guia de transporte de cada requisição do Rota Vital.

## Caminho escolhido

**Caminho A: ElasticMQ local em Docker.** Como a máquina não tinha Python nem AWS CLI instalados, rodei o produtor, os consumidores e a própria AWS CLI dentro de um container (`python:3.12-slim` + `boto3` + `awscli`, veja o `Dockerfile`). Todos os containers ficam na mesma rede Docker (`mq`), então o endereço da fila é `http://elasticmq:9324`, passado pela variável `SQS_ENDPOINT` (o padrão, sem a variável, é `http://localhost:9324`, como no enunciado).

O código é o do enunciado, com duas mudanças pequenas:
- o endpoint vem da variável `SQS_ENDPOINT`;
- o consumidor imprime o hostname do container além do PID, porque em containers diferentes os dois processos têm PID 1 e não daria para distinguir quem processou cada mensagem.

## Como rodar

Pré-requisito: só o Docker. No Windows, usar o Git Bash.

```bash
# 1. Rede e fila (deixar rodando)
docker network create mq
docker run -d --rm --name elasticmq --network mq -p 9324:9324 softwaremill/elasticmq-native

# 2. Imagem com Python, boto3 e AWS CLI
docker build -t mensageria .

# variáveis usadas abaixo (credenciais falsas: o ElasticMQ aceita qualquer valor)
E="-e SQS_ENDPOINT=http://elasticmq:9324 -e AWS_ACCESS_KEY_ID=x -e AWS_SECRET_ACCESS_KEY=x -e AWS_DEFAULT_REGION=us-east-1"

# 3. Criar a fila com visibility timeout de 15 s
docker run --rm --network mq $E mensageria \
  aws sqs create-queue --queue-name guias --attributes VisibilityTimeout=15 \
  --endpoint-url http://elasticmq:9324

# 4. Um consumidor (terminal 1) e o produtor (terminal 2)
docker run --rm -it --name c1 --hostname c1 --network mq $E mensageria python consumidor.py
docker run --rm --network mq $E mensageria python produtor.py

# 5. Dois consumidores: parar tudo, limpar a fila e abrir dois terminais
docker run --rm --network mq $E mensageria aws sqs purge-queue \
  --queue-url http://elasticmq:9324/000000000000/guias --endpoint-url http://elasticmq:9324
docker run --rm -it --name consumidorA --hostname consumidorA --network mq $E mensageria python consumidor.py
docker run --rm -it --name consumidorB --hostname consumidorB --network mq $E mensageria python consumidor.py
docker run --rm --network mq $E mensageria python produtor.py
```

## Evidências (pasta `evidencias/`)

| Arquivo | O que mostra |
|---|---|
| `01-criar-fila.txt` | `create-queue` devolvendo a QueueUrl e `get-queue-attributes` confirmando `VisibilityTimeout = 15` |
| `02-produtor-1-consumidor.txt` | Produtor: "21 mensagens enviadas" |
| `03-um-consumidor.txt` | Um consumidor gera as 20 guias (R-001 a R-020, em ordem) e a mensagem inválida volta com `ApproximateReceiveCount` 1, 2, 3, 4 |
| `04-produtor-2-consumidores.txt` | Produtor na segunda rodada |
| `05-dois-consumidores.txt` | Logs com horário dos dois consumidores, separados e intercalados |

### O que observei

**Um consumidor:** as 20 guias saíram, e a inválida reapareceu a cada 15 s com o contador subindo (1, 2, 3, 4...), já que nunca é apagada.

**Dois consumidores:** a divisão foi praticamente meio a meio, alternada: o `consumidorA` ficou com R-001, 003, 005… 019 e o `consumidorB` com R-002, 004… 020. Olhando cada consumidor isoladamente a sequência é crescente, mas não existe uma ordem global garantida: as mensagens são processadas em paralelo por dois processos. A mensagem inválida também alternou entre os consumidores, sempre com 15 s de intervalo:

```
22:00:42.755 consumidorA falhou ... ApproximateReceiveCount: 1
22:00:57.781 consumidorB falhou ... ApproximateReceiveCount: 2
22:01:12.793 consumidorA falhou ... ApproximateReceiveCount: 3
22:01:27.816 consumidorB falhou ... ApproximateReceiveCount: 4
```

## Perguntas

> **TODO (aluno):** as respostas abaixo são um rascunho. A rubrica pede "com as palavras do estudante": revise e reescreva com as suas.

**1. Por que o consumidor só apaga a mensagem depois de processar? O que aconteceria se apagasse antes?**
Apagar é a confirmação de que o trabalho foi feito. Enquanto não apaga, a mensagem só fica invisível pelo visibility timeout; se o consumidor cair ou der erro no meio do processamento, ela volta para a fila e outro consumidor tenta. Se apagasse antes de processar e o processamento falhasse (ou o processo morresse), a mensagem estaria perdida: a guia daquela requisição nunca seria gerada e ninguém saberia.

**2. Com dois consumidores, como as mensagens se dividiram? A ordem foi mantida? O que a documentação do SQS diz sobre ordem nas filas padrão?**
Dividiram-se alternadamente, 10 para cada (ímpares no A, pares no B). Cada consumidor viu suas mensagens em ordem crescente, mas o conjunto foi processado em paralelo, então não há ordem global garantida. A documentação diz que a fila padrão faz "best-effort ordering": normalmente entrega na ordem de envio, mas pode entregar fora de ordem. Quem precisa de ordem estrita usa uma fila FIFO (com `MessageGroupId`).

**3. A fila padrão garante entrega pelo menos uma vez, e a mesma mensagem pode chegar duas vezes. O que isso exige do consumidor? Como vocês o tornariam idempotente?**
Exige que processar a mesma mensagem duas vezes tenha o mesmo efeito que processar uma. No caso, usaria o `requisicaoId` como chave: antes de emitir a guia, verifico se já existe guia `G-<requisicaoId>` (por exemplo, numa tabela com chave única ou um `INSERT ... ON CONFLICT DO NOTHING`); se já existe, não emito de novo e só apago a mensagem. Assim uma reentrega não gera guia duplicada.

**4. Expliquem o visibility timeout com o que viram na mensagem inválida. Para que serve uma DLQ?**
Quando um consumidor recebe a mensagem, ela fica invisível para os outros por 15 s. Como a inválida dá erro e não é apagada, depois de 15 s ela fica visível de novo e é entregue outra vez, com `ApproximateReceiveCount` aumentando: foi o que aconteceu às 22:00:42, :57, 22:01:12, :27. Sem limite, ela ficaria voltando para sempre, gastando processamento. A DLQ (fila de mensagens mortas) recebe a mensagem depois de `maxReceiveCount` tentativas (por exemplo 3), tirando-a da fila principal e guardando-a para alguém investigar.

**5. No Rota Vital, qual a diferença entre o hospital chamar a emissão de guia diretamente (síncrono) e passar por uma fila (assíncrono)? O que se ganha e o que se perde?**
Síncrono: o hospital chama o serviço de guias e espera a resposta; se o serviço estiver lento ou fora do ar, o pedido do hospital falha ou trava. Assíncrono: o hospital só publica o pedido na fila e segue; os consumidores emitem as guias quando puderem.
Ganha-se desacoplamento (o hospital não depende do serviço de guias estar no ar), absorção de picos (a fila acumula e os consumidores processam no seu ritmo), escala horizontal (basta subir mais consumidores) e retentativa automática. Perde-se a resposta imediata (o hospital não recebe a guia na hora e precisa de outro jeito de saber o resultado), ordem garantida, e ganha-se complexidade: duplicatas (idempotência), mensagens com erro (DLQ) e mais uma peça de infraestrutura para monitorar.

## Uso de IA

> **TODO (aluno):** confirme/ajuste esta seção.

- **Ferramenta:** Claude Code (Anthropic).
- **Finalidade:** montar o ambiente em Docker (Dockerfile com Python, boto3 e AWS CLI, já que a máquina não tinha Python/AWS CLI), executar os testes, capturar as saídas em `evidencias/` e rascunhar o README e as respostas.
- **Como validei:** rodei os comandos e conferi nas saídas que as 20 guias foram geradas, que a divisão entre os dois consumidores aconteceu e que a mensagem inválida voltou a cada 15 s com `ApproximateReceiveCount` aumentando; conferi as respostas com a documentação do SQS (visibility timeout, filas padrão, DLQ).

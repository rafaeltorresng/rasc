| Set | Lang | Clips (term / control) | Recall exact off → on | Recall loose off → on | WER off → on | False ins. controls (introduced) | False ins. term sentences (introduced) | Better / worse |
|---|---|---|---|---|---|---|---|---|
| synthetic | en | 30 / 16 | 50.0% → **63.8%** (29/58 → 37) | 60.3% → 70.7% | 8.48% → 6.97% | 0 (0) in 0/16 | 0 (0) in 0/30 | 4 / 0 |
| synthetic | es | 16 / 4 | 31.2% → **37.5%** (10/32 → 12) | 31.2% → 37.5% | 44.20% → 42.75% | 0 (0) in 0/4 | 0 (0) in 0/16 | 2 / 0 |
| synthetic | pt | 280 / 100 | 32.1% → **53.8%** (168/524 → 282) | 37.4% → 55.5% | 22.40% → 19.14% | 0 (0) in 0/100 | 0 (0) in 0/280 | 84 / 0 |
| **all** | **all** | 326 / 120 | 33.7% → **53.9%** (207/614 → 331) | 39.3% → 56.0% | 21.97% → 18.94% | 0 (0) in 0/120 | 0 (0) in 0/326 | 90 / 0 |

**Per voice (term recall exact, off → on; WER off → on)**

| Set | Lang | Voice | Recall exact | WER |
|---|---|---|---|---|
| synthetic | en | Eddy (English (US)) | 41.4% → 51.7% | 9.70% → 9.09% |
| synthetic | en | Samantha | 58.6% → 75.9% | 7.27% → 4.85% |
| synthetic | es | Eddy (Spanish (Mexico)) | 43.8% → 50.0% | 33.33% → 31.88% |
| synthetic | es | Flo (Spanish (Mexico)) | 18.8% → 25.0% | 55.07% → 53.62% |
| synthetic | pt | Eddy (Portuguese (Brazil)) | 32.8% → 54.2% | 20.94% → 18.09% |
| synthetic | pt | Flo (Portuguese (Brazil)) | 22.9% → 41.2% | 32.59% → 29.62% |
| synthetic | pt | Luciana | 42.7% → 67.2% | 15.74% → 11.77% |
| synthetic | pt | Reed (Portuguese (Brazil)) | 29.8% → 52.7% | 20.32% → 17.10% |

**False insertions introduced by the corrector (term inserted that the reference does not contain)**

| Clip | Kind | Sanitized span → corrected span | Term |
|---|---|---|---|
| none | | | |

**Clips changed by the vocabulary (edit distance vs reference)**

| Clip | Δ edits | Δ term hits | Off | On |
|---|---:|---:|---|---|
| pt60-eddy (better) | +0 | +1 | O ansible configura os servidores novos. | O Ansible configura os servidores novos. |
| pt47-luciana (better) | +0 | +1 | O Next JS está dando erro de hidratação na página. | O Next.js está dando erro de hidratação na página. |
| pt46-luciana (better) | +0 | +1 | O deploy no Heroku falhou por causa da versão do Node JS. | O deploy no Heroku falhou por causa da versão do Node.js. |
| pt39-reed (better) | +0 | +1 | O supabase está bloqueado à consulta por causa da poliquia. | O Supabase está bloqueado à consulta por causa da poliquia. |
| pt39-eddy (better) | +0 | +1 | O supabase está bloqueado a consulta por causa da poliquia. | O Supabase está bloqueado a consulta por causa da poliquia. |
| pt25-luciana (better) | +0 | +2 | Usa o PNPM no monorepo em vez do NPM. | Usa o pnpm no monorepo em vez do npm. |
| pt25-flo (better) | +0 | +2 | Usa o PNPM no repo em vez do NPM. | Usa o pnpm no repo em vez do npm. |
| pt25-eddy (better) | +0 | +2 | Usa o PNPM no monorepo em vez do NPM. | Usa o pnpm no monorepo em vez do npm. |
| pt24-reed (better) | +0 | +1 | Publica o pacote no NPM e atualiza o servir. | Publica o pacote no npm e atualiza o servir. |
| pt24-eddy (better) | +0 | +1 | Publica o pacote no NPM e atualiza o servir. | Publica o pacote no npm e atualiza o servir. |
| en15-samantha (better) | +0 | +1 | Move the TypeScript types into the Monorepo package. | Move the TypeScript types into the monorepo package. |
| en15-eddy (better) | +0 | +1 | Move the TypeScript types into the Monorepo package. | Move the TypeScript types into the monorepo package. |
| en14-samantha (better) | +0 | +1 | The next JS build fails on Versal. | The Next.js build fails on Versal. |
| en14-eddy (better) | +0 | +1 | The next JS build fails on Versal. | The Next.js build fails on Versal. |
| pt67-luciana (better) | -1 | +1 | O artefact do build sumiu do pipeline. | O artifact do build sumiu do pipeline. |
| pt67-eddy (better) | -1 | +1 | O artifac te dublis sumiu do peperene. | O artifact dublis sumiu do peperene. |
| pt62-reed (better) | -1 | +1 | A migração da GRDB quebrou a janela do apliquete. | A migração da GRDB quebrou a janela do AppKit. |
| pt62-flo (better) | -1 | +1 | A migração da GRDM quebrou a janela do apliquete. | A migração da GRDM quebrou a janela do AppKit. |
| pt62-eddy (better) | -1 | +1 | A migração da GRDB quebrou a janela do apliquete. | A migração da GRDB quebrou a janela do AppKit. |
| pt60-reed (better) | -1 | +1 | O ancibly configura os servidores novos. | O Ansible configura os servidores novos. |
| pt59-reed (better) | -1 | +1 | Migra os repositórios do Bitbooket para o Gitume. | Migra os repositórios do Bitbucket para o Gitume. |
| pt59-eddy (better) | -1 | +1 | Migra os repositórios do Meetbooket para o Gitube. | Migra os repositórios do Meetbooket para o GitHub. |
| pt57-luciana (better) | -1 | +1 | O MongoDebe e o Misco estão no mesmo servidor. | O MongoDB e o Misco estão no mesmo servidor. |
| pt56-luciana (better) | -1 | +1 | O Bjango e o Flask tratam isso de um jeito diferente. | O Django e o Flask tratam isso de um jeito diferente. |
| pt55-reed (better) | -1 | +1 | Pega o estreão e faz o rebase de novo. | Pega o upstream e faz o rebase de novo. |
| pt55-flo (better) | -1 | +1 | Pega o estreno e faz o rebase de novo. | Pega o upstream e faz o rebase de novo. |
| pt55-eddy (better) | -1 | +1 | Pega o estreão e faz o rebase de novo. | Pega o upstream e faz o rebase de novo. |
| pt52-reed (better) | -1 | +1 | O SDK de cotlin não suporta essa chamada. | O SDK de Kotlin não suporta essa chamada. |
| pt52-luciana (better) | -1 | +1 | O SDK de Cotlin não o suporta essa chamada. | O SDK de Kotlin não o suporta essa chamada. |
| pt52-eddy (better) | -1 | +1 | O SDK de cotlin não suporta essa chamada. | O SDK de Kotlin não suporta essa chamada. |
| pt50-reed (better) | -1 | +1 | Abre o merge request no jetlab. | Abre o merge request no GitLab. |
| pt50-flo (better) | -1 | +0 | Abreu mergy casting ojitlami. | Abreu merge casting ojitlami. |
| pt49-reed (better) | -1 | +1 | Configura o VIT para gerar o source map. | Configura o Vite para gerar o source map. |
| pt49-luciana (better) | -1 | +1 | Configura o VIT para gerar o source map. | Configura o Vite para gerar o source map. |
| pt49-eddy (better) | -1 | +1 | Configura o VIT para gerar o source map. | Configura o Vite para gerar o source map. |
| pt45-reed (better) | -1 | +1 | O terraforme vai recriar o custer na GCP. | O Terraform vai recriar o custer na GCP. |
| pt45-eddy (better) | -1 | +1 | O terraforme vai criar o custer na GCP. | O Terraform vai criar o custer na GCP. |
| pt44-eddy (better) | -1 | +1 | Cria um orquitray novo para essa branche. | Cria um orquitray novo para essa branch. |
| pt43-reed (better) | -1 | +1 | Atualiza o submodulo e faça coach da versão nova. | Atualiza o submodule e faça coach da versão nova. |
| pt43-flo (better) | -1 | +1 | Atualiza o submodulo e fácil coaching da versão nova. | Atualiza o submodule e fácil coaching da versão nova. |
| pt43-eddy (better) | -1 | +1 | Atualiza o submodulo e faça coach da versão nova. | Atualiza o submodule e faça coach da versão nova. |
| pt41-luciana (better) | -1 | +1 | Abre o GIF do último comite e me explica. | Abre o GIF do último commit e me explica. |
| pt36-reed (better) | -1 | +2 | O serviço GRPC usa protobull para serializar as mensagens. | O serviço gRPC usa protobuf para serializar as mensagens. |
| pt36-luciana (better) | -1 | +2 | O serviço GRPC usa Protobuff para serializar as mensagens. | O serviço gRPC usa protobuf para serializar as mensagens. |
| pt36-flo (better) | -1 | +2 | O serviço GRPC usa protobull para serializar as mensagens. | O serviço gRPC usa protobuf para serializar as mensagens. |
| pt36-eddy (better) | -1 | +2 | O serviço GRPC usa protobu para serializar as mensagens. | O serviço gRPC usa protobuf para serializar as mensagens. |
| pt35-reed (better) | -1 | +1 | Usa grapic em vez de REST nessa tela. | Usa GraphQL em vez de REST nessa tela. |
| pt35-flo (better) | -1 | +1 | Usa grapic with vezes de REST nessa tela. | Usa GraphQL with vezes de REST nessa tela. |
| pt35-eddy (better) | -1 | +1 | Usa grapic em vez de REST nessa tela. | Usa GraphQL em vez de REST nessa tela. |
| pt32-luciana (better) | -1 | +1 | O excode Now está mostrando o preview do Swift Chiri Uai. | O Xcode Now está mostrando o preview do Swift Chiri Uai. |
| pt32-flo (better) | -1 | +1 | Os códigos não estão mostrando o preview do Swiftway. | Os códigos não estão mostrando o preview do SwiftUI. |
| pt27-reed (better) | -1 | +1 | Liga Friaturi flag só para os usuários internos. | Liga feature flag só para os usuários internos. |
| pt27-luciana (better) | -1 | +1 | Liga a Fiaturi flag só para os usuários internos. | Liga a feature flag só para os usuários internos. |
| pt27-eddy (better) | -1 | +1 | Liga a Friaturi flag só para os usuários internos. | Liga a feature flag só para os usuários internos. |
| pt25-reed (better) | -1 | +3 | Usa o PNPM no monorempo em vez do NPM. | Usa o pnpm no monorepo em vez do npm. |
| pt24-flo (better) | -1 | +2 | Publica o pacote no NPM e atualiza o semer. | Publica o pacote no npm e atualiza o semver. |
| pt22-eddy (better) | -1 | +1 | Tem um diadloque quando duas triades acessam o banco. | Tem um deadlock quando duas triades acessam o banco. |
| pt19-reed (better) | -1 | +1 | Configura o CORS no midware do servidor. | Configura o CORS no middleware do servidor. |
| pt19-eddy (better) | -1 | +1 | Configura o CORS no midware do servidor. | Configura o CORS no middleware do servidor. |
| pt18-reed (better) | -1 | +1 | Escreve uma rejex que valida o formato do ídolo. | Escreve uma regex que valida o formato do ídolo. |
| pt18-eddy (better) | -1 | +1 | Escreve uma rejex que valida o formato do widged. | Escreve uma regex que valida o formato do widged. |
| pt17-flo (better) | -1 | +1 | Faz um reflactor desse valor sem mudar o comportamento. | Faz um refactor desse valor sem mudar o comportamento. |
| pt15-reed (better) | -1 | +1 | O chip script está reclamando do retorno dessa função assinc. | O chip script está reclamando do retorno dessa função async. |
| pt15-luciana (better) | -1 | +1 | O TypeScript está reclamando do retorno dessa função asinq. | O TypeScript está reclamando do retorno dessa função async. |
| pt14-luciana (better) | -1 | +1 | Roda o S. Lint e o Pretier antes de subir. | Roda o S. Lint e o Prettier antes de subir. |
| pt14-flo (better) | -1 | +1 | Holga is linked e o precier chis de subire. | Holga is linked e o Prettier chis de subire. |
| pt12-reed (better) | -1 | +1 | Cria o modelo do Pidatic para validar o pailoagem. | Cria o modelo do Pydantic para validar o pailoagem. |
| pt12-eddy (better) | -1 | +1 | Cria o modelo do Pidatic para validar o pailage. | Cria o modelo do Pydantic para validar o pailage. |
| pt11-reed (better) | -1 | +1 | Adicionam teste com teste para esse endpoint do Fastup. | Adicionam teste com teste para esse endpoint do FastAPI. |
| pt11-flo (better) | -1 | +1 | Adesso é um teste com teste para esse depointe do Fastup. | Adesso é um teste com teste para esse depointe do FastAPI. |
| pt11-eddy (better) | -1 | +1 | Adicionam teste com teste para esse endpoint do Fastup. | Adicionam teste com teste para esse endpoint do FastAPI. |
| pt08-luciana (better) | -1 | +1 | Escreve um Docker Fill Multistage para essa aplicação ou Python. | Escreve um Dockerfile Multistage para essa aplicação ou Python. |
| pt04-reed (better) | -1 | +1 | Esse committe quebrou o build de noji tubi. | Esse commit quebrou o build de noji tubi. |
| pt04-luciana (better) | -1 | +1 | Esse cômite quebrou o build Nugit Rabbi. | Esse commit quebrou o build Nugit Rabbi. |
| pt03-eddy (better) | -1 | +1 | Dá rebase na brancha X de abrir o pull request. | Dá rebase na branch X de abrir o pull request. |
| pt02-reed (better) | -1 | +1 | Faz o merge da branche de viatura depois que eu sei passar. | Faz o merge da branch de viatura depois que eu sei passar. |
| pt02-flo (better) | -1 | +1 | Faz o merge da branche de feature depois que eu sei passar. | Faz o merge da branch de feature depois que eu sei passar. |
| pt02-eddy (better) | -1 | +1 | Faz o merge da branche de viatura e depois que eu sei passar. | Faz o merge da branch de viatura e depois que eu sei passar. |
| es02-flo (better) | -1 | +1 | Pasa el verge de la branche cuando pasa el C. | Pasa el verge de la branch cuando pasa el C. |
| es02-eddy (better) | -1 | +1 | Haz el verge de la branche cuando pase el C. | Haz el verge de la branch cuando pase el C. |
| en11-samantha (better) | -1 | +1 | Runny Slint and prettier before committing. | Runny ESLint and prettier before committing. |
| en10-samantha (better) | -1 | +1 | The JWT expires too early on localhist. | The JWT expires too early on localhost. |
| en04-eddy (better) | -1 | +1 | Add a python for the Fistopi endpoint. | Add a python for the FastAPI endpoint. |
| pt67-reed (better) | -2 | +2 | O artifacti do meu de sumiu do Pelene. | O artifact do meu de sumiu do pipeline. |
| pt67-flo (better) | -2 | +2 | O artifacito building sumil do pepelini. | O artifact building sumil do pipeline. |
| pt62-luciana (better) | -2 | +1 | A migração da GRDB quebrou a janela do APP kit. | A migração da GRDB quebrou a janela do AppKit. |
| pt57-flo (better) | -2 | +2 | O Mugim e o Miskill estão no mesmo servidor. | O MongoDB e o MySQL estão no mesmo servidor. |
| pt57-eddy (better) | -2 | +2 | O Mugim e o Miskill estão no mesmo servidor. | O MongoDB e o MySQL estão no mesmo servidor. |
| pt45-flo (better) | -2 | +1 | O terra forma vai recriar o moster na GCP. | O Terraform vai recriar o moster na GCP. |
| pt34-luciana (better) | -2 | +1 | Faz o deploy na Vercel e configura o domínio na Cloud Flare. | Faz o deploy na Vercel e configura o domínio na Cloudflare. |
| pt34-flo (better) | -2 | +1 | Faz o deploy na versão e configura o domínio na Cloud Flare. | Faz o deploy na versão e configura o domínio na Cloudflare. |
| pt27-flo (better) | -2 | +1 | Liga Freature Flags só para os usuários internos. | Liga feature flag só para os usuários internos. |
| pt26-flo (better) | -2 | +2 | O pepeline do Jenquins falhou no passo de lente. | O pipeline do Jenkins falhou no passo de lente. |
| pt24-luciana (better) | -2 | +2 | Publica o pacote no NPM e atualiza-o sem ver. | Publica o pacote no npm e atualiza-o semver. |
| pt20-reed (better) | -2 | +1 | O Lojin com Alt do YouTube está falhando no local hoste. | O Lojin com Alt do YouTube está falhando no localhost. |
| pt20-eddy (better) | -2 | +1 | O Lojin com o Alt do YouTube está falhando no local hoste. | O Lojin com o Alt do YouTube está falhando no localhost. |
| pt19-luciana (better) | -2 | +1 | Configura o cores no middle are do servidor. | Configura o cores no middleware do servidor. |
| pt18-luciana (better) | -2 | +2 | Escreve uma rejex que valida o formato do UID. | Escreve uma regex que valida o formato do UUID. |
| pt13-luciana (better) | -2 | +1 | Migra o banco de SQLite para Postgre SQL usando o Prisma. | Migra o banco de SQLite para PostgreSQL usando o Prisma. |
| pt12-luciana (better) | -2 | +2 | Cria o modelo do Pidantic para validar o pailoade. | Cria o modelo do Pydantic para validar o payload. |
| pt03-reed (better) | -2 | +2 | Dá revase na brancha X de abrir o puro request. | Dá rebase na branch X de abrir o puro request. |
| pt03-luciana (better) | -2 | +2 | Dá um rebase na brancha antes de abrir o pulo request. | Dá um rebase na branch antes de abrir o pull request. |
| en04-samantha (better) | -2 | +1 | Add a Py test for the fast happy endpoint. | Add a pytest for the fast happy endpoint. |
| pt50-luciana (better) | -3 | +2 | Abre merge recuesti no jit leb. | Abre merge request no GitLab. |

**Missed with vocabulary OFF (alias candidates)** (term, language: missed/expected -> what Parakeet wrote x count)

| Lang | Expected term | Missed / expected | Parakeet wrote (aligned span) |
|---|---|---:|---|
| pt | branch | 11/12 | `branche` ×4, `brancha` ×3, `branja` ×1, `Down` ×1, `saber` ×1, `marcha` ×1 |
| pt | GitHub | 10/12 | `YouTube` ×3, `(dropped)` ×2, `Rabbi` ×1, `tubi` ×1, `Gitube` ×1, `Gitune` ×1, `Gitume` ×1 |
| pt | CI | 8/8 | `sei` ×5, `C` ×2, `impress` ×1 |
| pt | async | 8/8 | `asinq` ×1, `SNC` ×1, `Senke` ×1, `assinc` ×1, `zinc` ×1, `SINC` ×1, `пора` ×1, `(dropped)` ×1 |
| pt | commit | 8/8 | `comitê` ×3, `(dropped)` ×2, `cômite` ×1, `committe` ×1, `comite` ×1 |
| pt | npm | 8/8 | `NPM  [case only]` ×8 |
| pt | stderr | 8/8 | `D` ×2, `xider` ×1, `os` ×1, `céu` ×1, `der` ×1, `nustider` ×1, `técnicos` ×1 |
| pt | Vercel | 7/8 | `versão` ×3, `cell` ×2, `cellul` ×1, `ourselves` ×1 |
| pt | API | 6/8 | `P` ×3, `SAP` ×2, `САП` ×1 |
| pt | Alembic | 4/4 | `limite` ×2, `alembic  [case only]` ×1, `Alimic` ×1 |
| pt | AppKit | 4/4 | `apliquete` ×3, `kit` ×1 |
| pt | CLI | 4/4 | `(dropped)` ×1, `clima` ×1, `azul` ×1, `clina` ×1 |
| pt | Cloudflare | 4/4 | `Flare` ×2, `Fly` ×2 |
| pt | Cypress | 4/4 | `presses` ×2, `saipras` ×1, `the` ×1 |
| pt | Docker | 4/4 | `blocker` ×2, `docker  [case only]` ×1, `locker` ×1 |
| pt | Dockerfile | 4/4 | `bloqueio` ×2, `Docker` ×1, `filho` ×1 |
| pt | ESLint | 4/4 | `Lint` ×1, `zinch` ×1, `linked` ×1, `(dropped)` ×1 |
| pt | FastAPI | 4/4 | `Fastup` ×3, `AP` ×1 |
| pt | GraphQL | 4/4 | `grapic` ×3, `L` ×1 |
| pt | ILIKE | 4/4 | `que` ×2, `(dropped)` ×1, `elíquia` ×1 |
| pt | Kotlin | 4/4 | `cotlin` ×2, `Cotlin` ×1, `(dropped)` ×1 |
| pt | Lambda | 4/4 | `lambda  [case only]` ×2, `lâmina` ×2 |
| pt | MongoDB | 4/4 | `Mugim` ×2, `MongoDebe` ×1, `Mugodim` ×1 |
| pt | MySQL | 4/4 | `Miskill` ×2, `Misco` ×1, `Míski` ×1 |
| pt | Next.js | 4/4 | `Neste. JS` ×2, `Next JS` ×1, `mestre, JS` ×1 |
| pt | Nginx | 4/4 | `Jinx` ×2, `GIMPs` ×1, `GIX` ×1 |
| pt | Node.js | 4/4 | `log JS` ×2, `Node JS` ×1, `Lodge JS` ×1 |
| pt | OAuth | 4/4 | `Alt` ×2, `lout` ×1, `aute` ×1 |
| pt | Playwright | 4/4 | `complete` ×3, `Playurity` ×1 |
| pt | PostgreSQL | 4/4 | `grasp` ×2, `SQL` ×1, `grasque` ×1 |
| pt | Prettier | 4/4 | `Pretier` ×1, `(dropped)` ×1, `precier` ×1, `zinchio` ×1 |
| pt | Pydantic | 4/4 | `Pidatic` ×2, `Pidantic` ×1, `Pinachic` ×1 |
| pt | Rails | 4/4 | `raios` ×2, `raio` ×2 |
| pt | Redis | 4/4 | `registro` ×2, `redes` ×1, `lendis` ×1 |
| pt | SwiftUI | 4/4 | `Uai` ×1, `i` ×1, `Swiftway` ×1, `2` ×1 |
| pt | Tailwind | 4/4 | `Taiwan` ×3, `Indy` ×1 |
| pt | UUID | 4/4 | `UID` ×1, `widged` ×1, `IG` ×1, `ídolo` ×1 |
| pt | Vite | 4/4 | `VIT` ×3, `VIX` ×1 |
| pt | Xcode | 4/4 | `Scott` ×2, `excode` ×1, `códigos` ×1 |
| pt | artifact | 4/4 | `artefact` ×1, `artifac` ×1, `(dropped)` ×1, `artifacti` ×1 |
| pt | await | 4/4 | `white` ×1, `alight` ×1, `оленщи` ×1, `Sinclair` ×1 |
| pt | deadlock | 4/4 | `aqui` ×1, `diadloque` ×1, `badloque` ×1, `diálogo` ×1 |
| pt | diff | 4/4 | `dia` ×3, `GIF` ×1 |
| pt | feature flag | 4/4 | `Friaturi flag` ×2, `Fiaturi flag` ×1, `Freature Flags` ×1 |
| pt | gRPC | 4/4 | `GRPC  [case only]` ×4 |
| pt | lint | 4/4 | `lente` ×3, `Lynch` ×1 |
| pt | linter | 4/4 | `(dropped)` ×3, `Linter  [case only]` ×1 |
| pt | middleware | 4/4 | `midware` ×2, `are` ×1, `e` ×1 |
| pt | payload | 4/4 | `pailoade` ×1, `pailage` ×1, `pailoge` ×1, `pailoagem` ×1 |
| pt | pipeline | 4/8 | `pepeline` ×1, `peperene` ×1, `pepelini` ×1, `Pelene` ×1 |
| pt | pnpm | 4/4 | `PNPM  [case only]` ×4 |
| pt | pod | 4/4 | `pódio` ×3, `D` ×1 |
| pt | protobuf | 4/4 | `protobull` ×2, `Protobuff` ×1, `protobu` ×1 |
| pt | pytest | 4/4 | `teste` ×3, `test` ×1 |
| pt | regex | 4/4 | `rejex` ×3, `BGEX` ×1 |
| pt | semver | 4/4 | `servir` ×2, `ver` ×1, `semer` ×1 |
| pt | squash | 4/4 | `quase` ×3, `Fascoas` ×1 |
| pt | stdin | 4/4 | `in` ×1, `string` ×1, `Legas` ×1, `G` ×1 |
| pt | stdout | 4/4 | `doce` ×1, `douche` ×1, `bote` ×1, `doute` ×1 |
| pt | upstream | 4/4 | `estreão` ×2, `pistreu` ×1, `estreno` ×1 |
| pt | worktree | 4/4 | `Osc3` ×1, `orquitray` ×1, `orquidra` ×1, `orquitrei` ×1 |
| pt | Ansible | 3/4 | `ansible  [case only]` ×1, `me` ×1, `ancibly` ×1 |
| pt | Azure | 3/4 | `e` ×2, `pé` ×1 |
| pt | Bitbucket | 3/4 | `Meetbooket` ×1, `Metimokichi` ×1, `Bitbooket` ×1 |
| pt | CORS | 3/8 | `cores` ×2, `ORS` ×1 |
| pt | GitLab | 3/4 | `leb` ×1, `ojitlami` ×1, `jetlab` ×1 |
| pt | Heroku | 3/4 | `cu` ×1, `loco` ×1, `locu` ×1 |
| pt | Netlify | 3/4 | `free` ×2, `seachonitrifi` ×1 |
| pt | SQLite | 3/4 | `Sclitch` ×1, `script` ×1, `sclitch` ×1 |
| pt | Supabase | 3/4 | `supabase  [case only]` ×2, `base` ×1 |
| pt | Terraform | 3/4 | `terraforme` ×2, `forma` ×1 |
| pt | TypeScript | 3/4 | `script` ×3 |
| pt | checkout | 3/4 | `coach` ×2, `coaching` ×1 |
| pt | cron | 3/4 | `Macron` ×1, `cronco` ×1, `pronto` ×1 |
| pt | localhost | 3/4 | `hoste` ×2, `noxy` ×1 |
| pt | merge | 3/12 | `Merge  [case only]` ×2, `bummergy` ×1 |
| pt | pull request | 3/4 | `pulo request` ×1, `diabriu pożypkę` ×1, `puro request` ×1 |
| pt | refactor | 3/4 | `refractor` ×1, `reflactor` ×1, `reflector` ×1 |
| pt | submodule | 3/4 | `submodulo` ×3 |
| en | API | 2/2 | `QLAPI` ×1, `PI` ×1 |
| es | API | 2/2 | `(dropped)` ×1, `website` ×1 |
| es | CI | 2/2 | `C` ×2 |
| en | CORS | 2/2 | `cores` ×2 |
| pt | Django | 2/4 | `Bjango` ×1, `Diabo` ×1 |
| en | ESLint | 2/2 | `Slint` ×1, `excellent` ×1 |
| en | FastAPI | 2/2 | `happy` ×1, `Fistopi` ×1 |
| es | GitHub | 2/2 | `too` ×1, `two` ×1 |
| en | GraphQL | 2/2 | `graph` ×1, `graphically` ×1 |
| en | Next.js | 2/2 | `next JS` ×2 |
| es | PR | 2/2 | `verre` ×1, `may` ×1 |
| en | Prettier | 2/2 | `prettier  [case only]` ×2 |
| pt | Prisma | 2/4 | `prisma  [case only]` ×2 |
| en | Vercel | 2/2 | `Versal` ×2 |
| es | async | 2/2 | `(dropped)` ×2 |
| es | await | 2/2 | `que` ×2 |
| es | branch | 2/2 | `branche` ×2 |
| en | localhost | 2/2 | `localhist` ×1, `localist` ×1 |
| es | merge | 2/2 | `verge` ×2 |
| pt | merge request | 2/4 | `merge recuesti` ×1, `Abreu mergy` ×1 |
| pt | monorepo | 2/4 | `repo` ×1, `monorempo` ×1 |
| en | monorepo | 2/2 | `Monorepo  [case only]` ×2 |
| en | pytest | 2/2 | `test` ×1, `python` ×1 |
| pt | rebase | 2/8 | `(dropped)` ×1, `revase` ×1 |
| en | rebase | 2/2 | `Rebase  [case only]` ×2 |
| es | staging | 2/2 | `Starting` ×1, `in` ×1 |
| en | AWS | 1/2 | `Oz` ×1 |
| pt | CSV | 1/4 | `ECSV` ×1 |
| pt | GRDB | 1/4 | `GRDM` ×1 |
| pt | HTTP | 1/4 | `OHTTP` ×1 |
| es | JSON | 1/2 | `a` ×1 |
| pt | JavaScript | 1/4 | `в` ×1 |
| pt | Jenkins | 1/4 | `Jenquins` ×1 |
| pt | PR | 1/4 | `perry` ×1 |
| pt | S3 | 1/4 | `LS3` ×1 |
| en | UUID | 1/2 | `wood` ×1 |
| pt | YAML | 1/4 | `EYAML` ×1 |
| en | async | 1/2 | `a` ×1 |
| en | await | 1/2 | `and` ×1 |
| pt | breakpoint | 1/4 | `arquip` ×1 |
| es | commit | 1/2 | `committee` ×1 |
| es | middleware | 1/2 | `lugar` ×1 |
| es | pod | 1/2 | `pop` ×1 |
| en | regex | 1/2 | `rejects` ×1 |
| pt | staging | 1/4 | `(dropped)` ×1 |

**Still missed with vocabulary ON** (term, language: missed/expected -> what Parakeet wrote x count)

| Lang | Expected term | Missed / expected | Parakeet wrote (aligned span) |
|---|---|---:|---|
| pt | GitHub | 9/12 | `YouTube` ×3, `(dropped)` ×2, `Rabbi` ×1, `tubi` ×1, `Gitune` ×1, `Gitume` ×1 |
| pt | CI | 8/8 | `sei` ×5, `C` ×2, `impress` ×1 |
| pt | stderr | 8/8 | `D` ×2, `xider` ×1, `os` ×1, `céu` ×1, `der` ×1, `nustider` ×1, `técnicos` ×1 |
| pt | Vercel | 7/8 | `versão` ×3, `cell` ×2, `cellul` ×1, `ourselves` ×1 |
| pt | API | 6/8 | `P` ×3, `SAP` ×2, `САП` ×1 |
| pt | async | 6/8 | `SNC` ×1, `Senke` ×1, `zinc` ×1, `SINC` ×1, `пора` ×1, `(dropped)` ×1 |
| pt | commit | 5/8 | `comitê` ×3, `(dropped)` ×2 |
| pt | Alembic | 4/4 | `limite` ×2, `alembic  [case only]` ×1, `Alimic` ×1 |
| pt | CLI | 4/4 | `(dropped)` ×1, `clima` ×1, `azul` ×1, `clina` ×1 |
| pt | Cypress | 4/4 | `presses` ×2, `saipras` ×1, `the` ×1 |
| pt | Docker | 4/4 | `blocker` ×2, `docker  [case only]` ×1, `locker` ×1 |
| pt | ESLint | 4/4 | `Lint` ×1, `zinch` ×1, `linked` ×1, `(dropped)` ×1 |
| pt | ILIKE | 4/4 | `que` ×2, `(dropped)` ×1, `elíquia` ×1 |
| pt | Lambda | 4/4 | `lambda  [case only]` ×2, `lâmina` ×2 |
| pt | Nginx | 4/4 | `Jinx` ×2, `GIMPs` ×1, `GIX` ×1 |
| pt | OAuth | 4/4 | `Alt` ×2, `lout` ×1, `aute` ×1 |
| pt | Playwright | 4/4 | `complete` ×3, `Playurity` ×1 |
| pt | Rails | 4/4 | `raios` ×2, `raio` ×2 |
| pt | Redis | 4/4 | `registro` ×2, `redes` ×1, `lendis` ×1 |
| pt | Tailwind | 4/4 | `Taiwan` ×3, `Indy` ×1 |
| pt | await | 4/4 | `white` ×1, `alight` ×1, `оленщи` ×1, `Sinclair` ×1 |
| pt | branch | 4/12 | `branja` ×1, `Down` ×1, `saber` ×1, `marcha` ×1 |
| pt | diff | 4/4 | `dia` ×3, `GIF` ×1 |
| pt | lint | 4/4 | `lente` ×3, `Lynch` ×1 |
| pt | linter | 4/4 | `(dropped)` ×3, `Linter  [case only]` ×1 |
| pt | pod | 4/4 | `pódio` ×3, `D` ×1 |
| pt | pytest | 4/4 | `teste` ×3, `test` ×1 |
| pt | squash | 4/4 | `quase` ×3, `Fascoas` ×1 |
| pt | stdin | 4/4 | `in` ×1, `string` ×1, `Legas` ×1, `G` ×1 |
| pt | stdout | 4/4 | `doce` ×1, `douche` ×1, `bote` ×1, `doute` ×1 |
| pt | worktree | 4/4 | `Osc3` ×1, `orquitray` ×1, `orquidra` ×1, `orquitrei` ×1 |
| pt | Azure | 3/4 | `e` ×2, `pé` ×1 |
| pt | CORS | 3/8 | `cores` ×2, `ORS` ×1 |
| pt | Dockerfile | 3/4 | `bloqueio` ×2, `filho` ×1 |
| pt | Heroku | 3/4 | `cu` ×1, `loco` ×1, `locu` ×1 |
| pt | Netlify | 3/4 | `free` ×2, `seachonitrifi` ×1 |
| pt | Next.js | 3/4 | `Neste. JS` ×2, `mestre, JS` ×1 |
| pt | Node.js | 3/4 | `log JS` ×2, `Lodge JS` ×1 |
| pt | PostgreSQL | 3/4 | `grasp` ×2, `grasque` ×1 |
| pt | SQLite | 3/4 | `Sclitch` ×1, `script` ×1, `sclitch` ×1 |
| pt | SwiftUI | 3/4 | `Uai` ×1, `i` ×1, `2` ×1 |
| pt | TypeScript | 3/4 | `script` ×3 |
| pt | UUID | 3/4 | `widged` ×1, `IG` ×1, `ídolo` ×1 |
| pt | Xcode | 3/4 | `Scott` ×2, `códigos` ×1 |
| pt | checkout | 3/4 | `coach` ×2, `coaching` ×1 |
| pt | cron | 3/4 | `Macron` ×1, `cronco` ×1, `pronto` ×1 |
| pt | deadlock | 3/4 | `aqui` ×1, `badloque` ×1, `diálogo` ×1 |
| pt | merge | 3/12 | `Merge  [case only]` ×2, `bummergy` ×1 |
| pt | payload | 3/4 | `pailage` ×1, `pailoge` ×1, `pailoagem` ×1 |
| en | API | 2/2 | `QLAPI` ×1, `PI` ×1 |
| es | API | 2/2 | `(dropped)` ×1, `website` ×1 |
| pt | Bitbucket | 2/4 | `Meetbooket` ×1, `Metimokichi` ×1 |
| es | CI | 2/2 | `C` ×2 |
| en | CORS | 2/2 | `cores` ×2 |
| pt | Cloudflare | 2/4 | `Fly` ×2 |
| es | GitHub | 2/2 | `too` ×1, `two` ×1 |
| en | GraphQL | 2/2 | `graph` ×1, `graphically` ×1 |
| pt | MySQL | 2/4 | `Misco` ×1, `Míski` ×1 |
| es | PR | 2/2 | `verre` ×1, `may` ×1 |
| pt | Prettier | 2/4 | `(dropped)` ×1, `zinchio` ×1 |
| en | Prettier | 2/2 | `prettier  [case only]` ×2 |
| pt | Prisma | 2/4 | `prisma  [case only]` ×2 |
| en | Vercel | 2/2 | `Versal` ×2 |
| es | async | 2/2 | `(dropped)` ×2 |
| es | await | 2/2 | `que` ×2 |
| es | merge | 2/2 | `verge` ×2 |
| pt | pull request | 2/4 | `diabriu pożypkę` ×1, `puro request` ×1 |
| en | rebase | 2/2 | `Rebase  [case only]` ×2 |
| pt | refactor | 2/4 | `refractor` ×1, `reflector` ×1 |
| pt | semver | 2/4 | `servir` ×2 |
| es | staging | 2/2 | `Starting` ×1, `in` ×1 |
| en | AWS | 1/2 | `Oz` ×1 |
| pt | Ansible | 1/4 | `me` ×1 |
| pt | CSV | 1/4 | `ECSV` ×1 |
| pt | Django | 1/4 | `Diabo` ×1 |
| en | ESLint | 1/2 | `excellent` ×1 |
| pt | FastAPI | 1/4 | `AP` ×1 |
| en | FastAPI | 1/2 | `happy` ×1 |
| pt | GRDB | 1/4 | `GRDM` ×1 |
| pt | GitLab | 1/4 | `ojitlami` ×1 |
| pt | GraphQL | 1/4 | `L` ×1 |
| pt | HTTP | 1/4 | `OHTTP` ×1 |
| es | JSON | 1/2 | `a` ×1 |
| pt | JavaScript | 1/4 | `в` ×1 |
| pt | Kotlin | 1/4 | `(dropped)` ×1 |
| pt | MongoDB | 1/4 | `Mugodim` ×1 |
| pt | PR | 1/4 | `perry` ×1 |
| pt | Pydantic | 1/4 | `Pinachic` ×1 |
| pt | S3 | 1/4 | `LS3` ×1 |
| pt | Supabase | 1/4 | `base` ×1 |
| en | UUID | 1/2 | `wood` ×1 |
| pt | Vite | 1/4 | `VIX` ×1 |
| pt | YAML | 1/4 | `EYAML` ×1 |
| en | async | 1/2 | `a` ×1 |
| en | await | 1/2 | `and` ×1 |
| pt | breakpoint | 1/4 | `arquip` ×1 |
| es | commit | 1/2 | `committee` ×1 |
| pt | localhost | 1/4 | `noxy` ×1 |
| en | localhost | 1/2 | `localist` ×1 |
| pt | merge request | 1/4 | `merge` ×1 |
| pt | middleware | 1/4 | `e` ×1 |
| es | middleware | 1/2 | `lugar` ×1 |
| pt | monorepo | 1/4 | `repo` ×1 |
| pt | pipeline | 1/8 | `peperene` ×1 |
| es | pod | 1/2 | `pop` ×1 |
| en | pytest | 1/2 | `python` ×1 |
| pt | rebase | 1/8 | `(dropped)` ×1 |
| pt | regex | 1/4 | `BGEX` ×1 |
| en | regex | 1/2 | `rejects` ×1 |
| pt | staging | 1/4 | `(dropped)` ×1 |
| pt | upstream | 1/4 | `pistreu` ×1 |

**Inflected or verb-like forms of vocabulary stems in transcripts** (off | on)

| Form | Count off | Count on |
|---|---:|---:|
| Push | 2 | 2 |
| comite | 1 | 0 |
| comites | 2 | 2 |
| comitizantes | 1 | 1 |
| comité | 2 | 2 |
| comitê | 7 | 7 |
| committe | 1 | 0 |
| committed | 2 | 2 |
| committee | 1 | 1 |
| committing | 2 | 2 |
| merger | 2 | 2 |

<p align="center"><img src="docs/images/icon.png" alt="Ícone do Lineright: três linhas coloridas e um visto verde" width="112"></p>
<h1 align="center">Lineright</h1>
<p align="center"><strong>Corrige português e inglês enquanto você digita, nos apps do Mac que você já usa.<br>Seu texto nunca sai do seu Mac.</strong></p>
<p align="center">
  <a href="https://github.com/VitorFerraz/Lineright/releases/latest/download/Lineright.dmg"><img src="https://img.shields.io/badge/Baixar_para_Mac-0B7350?style=for-the-badge&logo=apple&logoColor=white" alt="Baixar o Lineright para Mac" height="40"></a>
</p>
<p align="center">Grátis e de código aberto · Apple silicon · macOS 14 ou mais recente · <a href="README.md">Read in English</a></p>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/fix-pt-dark.gif">
  <img src="docs/images/fix-pt-light.gif" alt="O Lineright sublinha dois erros em uma frase. Um clique em cada um abre um cartão, e Aceitar corrige o texto." width="780">
</picture>
</p>

## O que ele faz

- **Sublinha os erros onde você escreve.** Mail, Notas, Chrome, Slack e a maioria dos apps com campo de texto. Clique na palavra e em Aceitar.
- **Entende os dois idiomas no mesmo texto.** Ele escolhe português do Brasil ou inglês frase por frase, então “O deploy foi adiado” não é erro.
- **Funciona offline.** Depois do primeiro download, a correção não precisa de internet nem de conta.
- **Reescreve, se você quiser.** Um modelo de IA opcional deixa o trecho mais natural, profissional, conciso ou amigável. Ele também roda no seu Mac, e nada muda sem a sua aprovação.

<table>
<tr>
<td width="50%" align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-pt-dark.png">
  <img src="docs/images/review-pt-light.png" alt="O painel de revisão lista três sugestões, com filtros de ortografia, gramática e estilo." width="420">
</picture>
<br><strong>Revise tudo de uma vez</strong><br>Control-Option-R
</td>
<td width="50%" align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/rewrite-pt-dark.png">
  <img src="docs/images/rewrite-pt-light.png" alt="O painel de reescrita compara a frase original com uma versão mais concisa." width="420">
</picture>
<br><strong>Compare antes de substituir</strong><br>Com o modelo de IA opcional
</td>
</tr>
</table>

## Instalação

**1. Baixe e arraste.** Abra o [Lineright.dmg](https://github.com/VitorFerraz/Lineright/releases/latest/download/Lineright.dmg) e arraste o Lineright para Aplicativos.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/install-1-pt-dark.png">
  <img src="docs/images/install-1-pt-light.png" alt="Arraste o ícone do Lineright para a pasta Aplicativos." width="420">
</picture>

**2. Libere a primeira abertura.** O Lineright ainda não é verificado pela Apple, porque isso exige uma conta paga de desenvolvedor. O macOS bloqueia o app na primeira vez:

1. Abra o Lineright em Aplicativos. Quando o macOS disser que não pode verificar o app, clique em **OK**, não em Mover para o Lixo.
2. Abra **Ajustes do Sistema > Privacidade e Segurança** e role até Segurança.
3. Clique em **Abrir Mesmo Assim** e confirme. O botão some cerca de uma hora depois do bloqueio. Se sumiu, abra o Lineright de novo.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/install-2-pt-dark.png">
  <img src="docs/images/install-2-pt-light.png" alt="Em Privacidade e Segurança, o botão Abrir Mesmo Assim ao lado do aviso sobre o Lineright." width="420">
</picture>

Para conferir o arquivo antes, compare o SHA-256 com o da [página da versão](https://github.com/VitorFerraz/Lineright/releases/latest): `shasum -a 256 ~/Downloads/Lineright.dmg`

**3. Siga a configuração.** Permita a Acessibilidade, que deixa o Lineright ler e corrigir o campo de texto em que você está, e baixe o corretor. O modelo de IA é opcional.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/setup-pt-dark.png">
  <img src="docs/images/setup-pt-light.png" alt="A janela de configuração: Acessibilidade permitida, corretor baixando e reescrita com IA opcional." width="420">
</picture>

O Lineright fica na barra de menus, perto do relógio. Ele não aparece no Dock.

## Como funciona

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/how-it-works-pt-dark.svg">
  <img src="docs/images/how-it-works-pt-light.svg" alt="Diagrama. No seu Mac: o app em que você escreve, o leitor do campo, o corretor, os sublinhados e o modelo de escrita opcional. GitHub e Hugging Face só fornecem downloads." width="900">
</picture>

[Abra o diagrama interativo](https://vitorferraz.github.io/Lineright/como-funciona.html), feito com o [Archify](https://github.com/tt-a1i/archify).

## Privacidade

O Lineright não tem servidor, conta nem coleta de dados de uso. Ele só acessa a internet nestes casos:

| Quando | Onde | Para quê |
|---|---|---|
| Uma vez, na configuração | GitHub | O corretor, 111 MB |
| Só se você pedir | Hugging Face | O modelo de IA, 2,6 GB |
| Uma vez por dia, e você pode desligar no menu | GitHub | O número da versão mais recente |
| Só quando você escolhe Atualizar no menu | GitHub | A versão nova do Lineright, cerca de 6 MB |

- Nenhum desses acessos leva o seu texto.
- Campos que o macOS marca como senha ou busca nunca são lidos, e um campo de senha continua ignorado depois que você escolhe mostrar a senha. Campos cujo nome indica senha, número de cartão, código ou login também são ignorados, mas uma senha visível em um campo sem um nome assim pode não ser reconhecida. Terminais, editores de código e gerenciadores de senhas começam desativados.
- O registro em `~/Library/Logs/Lineright.log` guarda tamanhos de texto e nomes de regras, nunca o texto.

## Atualizações

Quando há uma versão nova, o menu mostra **Atualizar para** e o número dela. Um clique baixa a versão, troca o app e o abre de novo. O Lineright só a instala se ela tiver sido assinada com o mesmo certificado da versão que você usa. Se a versão nova não abrir, a anterior volta.

Da versão 1.0.2 ou anterior, [instale a versão nova à mão](#instalação) mais uma vez.

## Atalhos

| Teclas | Ação |
|---|---|
| Control-Option-G | Sugestão no cursor |
| Control-Option-R | Revisar o texto ou reescrever a seleção |
| Esc | Fechar |

## Limites

- **Só Apple silicon** (M1 ou mais recente).
- **Testado à mão só no macOS 27.** Ele é feito para o macOS 14 em diante, mas versões antigas podem ter problemas. [Avise](https://github.com/VitorFerraz/Lineright/issues) se encontrar algum.
- Apps que desenham o próprio texto sem a Acessibilidade do macOS, como alguns jogos e programas de design, não podem ser revisados.
- Nenhum corretor é perfeito. Ele pode deixar erros passarem, e a IA pode mudar o sentido. Leia antes de aceitar.

## Desinstalar

Encerre o Lineright pela barra de menus e mova-o para o Lixo. Para remover também o corretor, o modelo e os ajustes, apague `~/Library/Application Support/Lineright` e `~/Library/Preferences/io.github.vitorferraz.lineright.plist`.

## Compilar

Você precisa de um Mac com Apple silicon e do Xcode com o Metal toolchain.

```bash
git clone https://github.com/VitorFerraz/Lineright.git
cd Lineright/App
swift test
scripts/build-app.sh
open build/Lineright.app
```

O [guia do código](App/README.md) e o [DESIGN.md](DESIGN.md) (cores, ícones e movimento) estão em inglês.

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icons-dark.gif">
  <img src="docs/images/icons-light.gif" alt="Doze ícones do app, cada um com a própria animação curta." width="560">
</picture>
</p>

## Créditos

O Lineright usa [LanguageTool](https://languagetool.org), [Eclipse Temurin](https://adoptium.net), [MLX](https://github.com/ml-explore/mlx-swift), [Gemma](https://ai.google.dev/gemma) e [Lucide](https://lucide.dev). É um projeto independente, não feito nem endossado por eles. Veja [todas as licenças](THIRD-PARTY-NOTICES.md).

O código do Lineright está sob a [licença MIT](LICENSE).

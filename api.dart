import 'dart:convert';
import 'dart:io';
import 'package:mysql_dart/mysql_dart.dart';

Future<MySQLConnection> abrirConexao() async {
  final conexao = await MySQLConnection.createConnection(
    host: '127.0.0.1',
    port: 3306,
    userName: 'root',
    password: '',
    databaseName: 'oficinageral',
    secure: false,
  );

  await conexao.connect();
  return conexao;
}

Future<void> responder(HttpResponse resposta, int status, Object dados) async {
  resposta.statusCode = status;
  resposta.headers.contentType =
      ContentType('application', 'json', charset: 'utf-8');
  resposta.write(jsonEncode(dados));
  await resposta.close();
}

// ---------------------------------------------------------------------------
// CARROS
// ---------------------------------------------------------------------------

Future<Map<String, String>?> lerCarro(HttpRequest requisicao) async {
  final texto = await utf8.decoder.bind(requisicao).join();
  final dados = jsonDecode(texto);
  if (dados is! Map ||
      dados['marcaCarro'] is! String ||
      dados['placaCarro'] is! String ||
      dados['proprietarioCarro'] is! String) {
    return null;
  }
  final marca = (dados['marcaCarro'] as String).trim();
  final placa = (dados['placaCarro'] as String).trim();
  final proprietario = (dados['proprietarioCarro'] as String).trim();
  if (marca.isEmpty || placa.isEmpty || proprietario.isEmpty) return null;
  return {
    'marcaCarro': marca,
    'placaCarro': placa,
    'proprietarioCarro': proprietario,
  };
}

Future<void> atender(HttpRequest requisicao) async {
  final metodo = requisicao.method;
  // Ignora segmentos vazios (trata /carros/ igual a /carros).
  final partes =
      requisicao.uri.pathSegments.where((s) => s.isNotEmpty).toList();
  MySQLConnection? conexao;

  try {
    if (partes.isEmpty || partes.first != 'carros' || partes.length > 2) {
      await responder(
          requisicao.response, 404, {'erro': 'Rota nao encontrada.'});
      return;
    }

    final colecao = partes.length == 1;
    final permitido = (colecao && (metodo == 'GET' || metodo == 'POST')) ||
        (!colecao &&
            (metodo == 'GET' || metodo == 'PUT' || metodo == 'DELETE'));
    if (!permitido) {
      await responder(
          requisicao.response, 405, {'erro': 'Metodo nao permitido.'});
      return;
    }

    int? id;
    if (!colecao) {
      id = int.tryParse(partes[1]);
      if (id == null || id <= 0) {
        await responder(requisicao.response, 400, {'erro': 'ID invalido.'});
        return;
      }
    }

    Map<String, String>? carro;
    if (metodo == 'POST' || metodo == 'PUT') {
      carro = await lerCarro(requisicao);
      if (carro == null) {
        await responder(requisicao.response, 400, {
          'erro': 'Informe marcaCarro, placaCarro e proprietarioCarro.'
        });
        return;
      }
    }

    conexao = await abrirConexao();

    if (metodo == 'GET') {
      // GET /carros -> lista todos
      if (colecao) {
        final resultadoLista = await conexao.execute(
          'SELECT `idCarro`, `marcaCarro`, `placaCarro`, '
          '`proprietarioCarro` '
          'FROM `tabelaCadastroCarros`',
        );
        final lista = resultadoLista.rows.map((linha) {
          final d = linha.assoc();
          return {
            'idCarro': int.tryParse(d['idCarro'] ?? '') ?? d['idCarro'],
            'marcaCarro': d['marcaCarro'],
            'placaCarro': d['placaCarro'],
            'proprietarioCarro': d['proprietarioCarro'],
          };
        }).toList();
        await responder(requisicao.response, 200, lista);
        return;
      }

      // GET /carros/:id -> busca um
      final resultado = await conexao.execute(
        'SELECT `idCarro`, `marcaCarro`, `placaCarro`, '
        '`proprietarioCarro` '
        'FROM `tabelaCadastroCarros` WHERE `idCarro` = :id',
        {'id': id},
      );

      if (resultado.rows.isEmpty) {
        await responder(
            requisicao.response, 404, {'erro': 'Carro nao encontrado.'});
        return;
      }

      final dados = resultado.rows.first.assoc();

      await responder(requisicao.response, 200, {
        'idCarro': int.tryParse(dados['idCarro'] ?? '') ?? dados['idCarro'],
        'marcaCarro': dados['marcaCarro'],
        'placaCarro': dados['placaCarro'],
        'proprietarioCarro': dados['proprietarioCarro'],
      });
      return;
    }

    if (metodo == 'POST') {
      await conexao.execute(
        'INSERT INTO `tabelaCadastroCarros` '
        '(`marcaCarro`, `placaCarro`, `proprietarioCarro`) '
        'VALUES (:marca, :placa, :proprietario)',
        {
          'marca': carro!['marcaCarro'],
          'placa': carro['placaCarro'],
          'proprietario': carro['proprietarioCarro'],
        },
      );
      final resultadoId =
          await conexao.execute('SELECT LAST_INSERT_ID() AS id');
      final novoId = int.tryParse(resultadoId.rows.first.colByName('id') ?? '');
      await responder(
          requisicao.response, 201, {'idCarro': novoId, ...carro});
      return;
    }

    // Confere se o carro existe antes de alterar ou excluir.
    final existente = await conexao.execute(
      'SELECT `idCarro` FROM `tabelaCadastroCarros` WHERE `idCarro` = :id',
      {'id': id},
    );
    if (existente.rows.isEmpty) {
      await responder(
          requisicao.response, 404, {'erro': 'Carro nao encontrado.'});
      return;
    }

    if (metodo == 'PUT') {
      await conexao.execute(
        'UPDATE `tabelaCadastroCarros` SET '
        '`marcaCarro` = :marca, `placaCarro` = :placa, '
        '`proprietarioCarro` = :proprietario WHERE `idCarro` = :id',
        {
          'marca': carro!['marcaCarro'],
          'placa': carro['placaCarro'],
          'proprietario': carro['proprietarioCarro'],
          'id': id,
        },
      );
      await responder(requisicao.response, 200, {
        'mensagem': 'Carro atualizado.',
        'idCarro': id,
        ...carro,
      });
      return;
    }

    if (metodo == 'DELETE') {
      await conexao.execute(
        'DELETE FROM `tabelaCadastroCarros` WHERE `idCarro` = :id',
        {'id': id},
      );
      await responder(
          requisicao.response, 200, {'mensagem': 'Carro excluido.'});
      return;
    }
  } on FormatException {
    await responder(requisicao.response, 400, {'erro': 'JSON invalido.'});
  } catch (erro) {
    stderr.writeln('Erro na API: $erro');
    await responder(requisicao.response, 500,
        {'erro': 'Erro interno no servidor ou no banco de dados.'});
  } finally {
    await conexao?.close();
  }
}

// ---------------------------------------------------------------------------
// CLIENTES
// ---------------------------------------------------------------------------

Future<Map<String, String>?> lerCliente(HttpRequest requisicao) async {
  final texto = await utf8.decoder.bind(requisicao).join();
  final dados = jsonDecode(texto);
  if (dados is! Map ||
      dados['nomeCliente'] is! String ||
      dados['contatoCliente'] is! String) {
    return null;
  }
  final cliente = (dados['nomeCliente'] as String).trim();
  final contato = (dados['contatoCliente'] as String).trim();
  if (cliente.isEmpty || contato.isEmpty) return null;
  return {
    'nomeCliente': cliente,
    'contatoCliente': contato,
  };
}

Future<void> atenderClientes(HttpRequest requisicao) async {
  final metodo = requisicao.method;
  // Ignora segmentos vazios (trata /cliente/ igual a /cliente).
  final partes =
      requisicao.uri.pathSegments.where((s) => s.isNotEmpty).toList();
  MySQLConnection? conexao;

  try {
    if (partes.isEmpty || partes.first != 'cliente' || partes.length > 2) {
      await responder(
          requisicao.response, 404, {'erro': 'Rota nao encontrada.'});
      return;
    }

    final colecao = partes.length == 1;
    final permitido = (colecao && (metodo == 'GET' || metodo == 'POST')) ||
        (!colecao &&
            (metodo == 'GET' || metodo == 'PUT' || metodo == 'DELETE'));
    if (!permitido) {
      await responder(
          requisicao.response, 405, {'erro': 'Metodo nao permitido.'});
      return;
    }

    int? id;
    if (!colecao) {
      id = int.tryParse(partes[1]);
      if (id == null || id <= 0) {
        await responder(requisicao.response, 400, {'erro': 'ID invalido.'});
        return;
      }
    }

    Map<String, String>? cliente;
    if (metodo == 'POST' || metodo == 'PUT') {
      cliente = await lerCliente(requisicao);
      if (cliente == null) {
        await responder(requisicao.response, 400,
            {'erro': 'Informe nomeCliente e contatoCliente.'});
        return;
      }
    }

    conexao = await abrirConexao();

    if (metodo == 'GET') {
      // GET /cliente -> lista todos
      if (colecao) {
        final resultadoLista = await conexao.execute(
          'SELECT `idCliente`, `nomeCliente`, `contatoCliente` '
          'FROM `tabelaCadastroCliente`',
        );
        final lista = resultadoLista.rows.map((linha) {
          final d = linha.assoc();
          return {
            'idCliente': int.tryParse(d['idCliente'] ?? '') ?? d['idCliente'],
            'nomeCliente': d['nomeCliente'],
            'contatoCliente': d['contatoCliente'],
          };
        }).toList();
        await responder(requisicao.response, 200, lista);
        return;
      }

      // GET /cliente/:id -> busca um
      final resultado = await conexao.execute(
        'SELECT `idCliente`, `nomeCliente`, `contatoCliente` '
        'FROM `tabelaCadastroCliente` WHERE `idCliente` = :id',
        {'id': id},
      );

      if (resultado.rows.isEmpty) {
        await responder(
            requisicao.response, 404, {'erro': 'Cliente nao encontrado.'});
        return;
      }

      final dados = resultado.rows.first.assoc();

      await responder(requisicao.response, 200, {
        'idCliente':
            int.tryParse(dados['idCliente'] ?? '') ?? dados['idCliente'],
        'nomeCliente': dados['nomeCliente'],
        'contatoCliente': dados['contatoCliente'],
      });
      return;
    }

    if (metodo == 'POST') {
      await conexao.execute(
        'INSERT INTO `tabelaCadastroCliente` '
        '(`nomeCliente`, `contatoCliente`) '
        'VALUES (:nome, :contato)',
        {
          'nome': cliente!['nomeCliente'],
          'contato': cliente['contatoCliente'],
        },
      );
      final resultadoId =
          await conexao.execute('SELECT LAST_INSERT_ID() AS id');
      final novoId = int.tryParse(resultadoId.rows.first.colByName('id') ?? '');
      await responder(
          requisicao.response, 201, {'idCliente': novoId, ...cliente});
      return;
    }

    // Confere se o cliente existe antes de alterar ou excluir.
    final existente = await conexao.execute(
      'SELECT `idCliente` FROM `tabelaCadastroCliente` WHERE `idCliente` = :id',
      {'id': id},
    );
    if (existente.rows.isEmpty) {
      await responder(
          requisicao.response, 404, {'erro': 'Cliente nao encontrado.'});
      return;
    }

    if (metodo == 'PUT') {
      await conexao.execute(
        'UPDATE `tabelaCadastroCliente` SET '
        '`nomeCliente` = :nome, `contatoCliente` = :contato '
        'WHERE `idCliente` = :id',
        {
          'nome': cliente!['nomeCliente'],
          'contato': cliente['contatoCliente'],
          'id': id,
        },
      );
      await responder(requisicao.response, 200, {
        'mensagem': 'Cliente atualizado.',
        'idCliente': id,
        ...cliente,
      });
      return;
    }

    if (metodo == 'DELETE') {
      await conexao.execute(
        'DELETE FROM `tabelaCadastroCliente` WHERE `idCliente` = :id',
        {'id': id},
      );
      await responder(
          requisicao.response, 200, {'mensagem': 'Cliente excluido.'});
      return;
    }
  } on FormatException {
    await responder(requisicao.response, 400, {'erro': 'JSON invalido.'});
  } catch (erro) {
    stderr.writeln('Erro na API: $erro');
    await responder(requisicao.response, 500,
        {'erro': 'Erro interno no servidor ou no banco de dados.'});
  } finally {
    await conexao?.close();
  }
}

// ---------------------------------------------------------------------------
// ESTOQUE
// ---------------------------------------------------------------------------

Future<Map<String, String>?> lerEstoque(HttpRequest requisicao) async {
  final texto = await utf8.decoder.bind(requisicao).join();
  final dados = jsonDecode(texto);
  if (dados is! Map ||
      dados['marcaCarro'] is! String ||
      dados['quantidadeEstoque'] is! int) {
    return null;
  }
  final marcaCarro = (dados['marcaCarro'] as String).trim();
  final quantidadeEstoque = (dados['quantidadeEstoque'] as int);
  if (marcaCarro.isEmpty || quantidadeEstoque) return null;
  return {
    'marcaCarro': marcaCarro,
    'quantidadeEstoque': quantidadeEstoque,
  };
}

Future<void> atenderEstoque(HttpRequest requisicao) async {
  final metodo = requisicao.method;
  // Ignora segmentos vazios (trata /cliente/ igual a /cliente).
  final partes =
      requisicao.uri.pathSegments.where((s) => s.isNotEmpty).toList();
  MySQLConnection? conexao;

  try {
    if (partes.isEmpty || partes.first != 'estoque' || partes.length > 2) {
      await responder(
          requisicao.response, 404, {'erro': 'Rota nao encontrada.'});
      return;
    }

    final colecao = partes.length == 1;
    final permitido = (colecao && (metodo == 'GET' || metodo == 'POST')) ||
        (!colecao &&
            (metodo == 'GET' || metodo == 'PUT' || metodo == 'DELETE'));
    if (!permitido) {
      await responder(
          requisicao.response, 405, {'erro': 'Metodo nao permitido.'});
      return;
    }

    int? id;
    if (!colecao) {
      id = int.tryParse(partes[1]);
      if (id == null || id <= 0) {
        await responder(requisicao.response, 400, {'erro': 'ID invalido.'});
        return;
      }
    }

    Map<String, String>? estoque;
    if (metodo == 'POST' || metodo == 'PUT') {
      estoque = await lerEstoque(requisicao);
      if (estoque == null) {
        await responder(requisicao.response, 400,
            {'erro': 'Informe marcaCarro e quantidadeEstoque.'});
        return;
      }
    }

    conexao = await abrirConexao();

    if (metodo == 'GET') {
      // GET /estoque -> lista todos
      if (colecao) {
        final resultadoLista = await conexao.execute(
          'SELECT `idEstoque`, `marcaCarro`, `quantidadeEstoque` '
          'FROM `tabelaestoquecarros`',
        );
        final lista = resultadoLista.rows.map((linha) {
          final d = linha.assoc();
          return {
            'idEstoque': int.tryParse(d['idEstoque'] ?? '') ?? d['idEstoque'],
            'marcaCarro': d['marcaCarro'],
            'quantidadeEstoque': d['quantidadeEstoque'],
          };
        }).toList();
        await responder(requisicao.response, 200, lista);
        return;
      }

      // GET /estoque/:id -> busca um
      final resultado = await conexao.execute(
        'SELECT `idEstoque`, `marcaCarro`, `quantidadeEstoque` '
        'FROM `tabelaestoquecarros` WHERE `idEstoque` = :id',
        {'id': id},
      );

      if (resultado.rows.isEmpty) {
        await responder(
            requisicao.response, 404, {'erro': 'Carro nao encontrado.'});
        return;
      }

      final dados = resultado.rows.first.assoc();

      await responder(requisicao.response, 200, {
        'idEstoque':
            int.tryParse(dados['idEstoque'] ?? '') ?? dados['idEstoque'],
        'marcaCarro': dados['marcaCarro'],
        'quantidadeEstoque': dados['quantidadeEstoque'],
      });
      return;
    }

    if (metodo == 'POST') {
      await conexao.execute(
        'INSERT INTO `tabelaestoquecarros` '
        '(`marcaCarro`, `quantidadeEstoque`) '
        'VALUES (:marca, :quantidade)',
        {
          'marca': estoque!['marcaCarro'],
          'quantidade': estoque['quantidadeEstoque'],
        },
      );
      final resultadoId =
          await conexao.execute('SELECT LAST_INSERT_ID() AS id');
      final novoId = int.tryParse(resultadoId.rows.first.colByName('id') ?? '');
      await responder(
          requisicao.response, 201, {'idEstoque': novoId, ...cliente});
      return;
    }

    // Confere se o cliente existe antes de alterar ou excluir.
    final existente = await conexao.execute(
      'SELECT `idEstoque` FROM `tabelaestoquecarros` WHERE `idEstoque` = :id',
      {'id': id},
    );
    if (existente.rows.isEmpty) {
      await responder(
          requisicao.response, 404, {'erro': 'Carro nao encontrado.'});
      return;
    }

    if (metodo == 'PUT') {
      await conexao.execute(
        'UPDATE `tabelaestoquecarros` SET '
        '`marcaCarro` = :marca, `quantidadeEstoque` = :quantidade '
        'WHERE `idEstoque` = :id',
        {
          'marca': estoque!['marcaCarro'],
          'quantidade': estoque['quantidadeEstoque'],
          'id': id,
        },
      );
      await responder(requisicao.response, 200, {
        'mensagem': 'Estoque atualizado.',
        'idEstoque': id,
        ...cliente,
      });
      return;
    }

    if (metodo == 'DELETE') {
      await conexao.execute(
        'DELETE FROM `tabelaestoquecarros` WHERE `idEstoque` = :id',
        {'id': id},
      );
      await responder(
          requisicao.response, 200, {'mensagem': 'Carro excluido.'});
      return;
    }
  } on FormatException {
    await responder(requisicao.response, 400, {'erro': 'JSON invalido.'});
  } catch (erro) {
    stderr.writeln('Erro na API: $erro');
    await responder(requisicao.response, 500,
        {'erro': 'Erro interno no servidor ou no banco de dados.'});
  } finally {
    await conexao?.close();
  }
}

// ---------------------------------------------------------------------------
// SERVIDOR
// ---------------------------------------------------------------------------

Future<void> main() async {
  // Inicia o servidor na porta 8080
  final servidor = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    8080,
  );

  print('API OficinaGeral em http://localhost:8080');

  // Aguarda as requisicoes HTTP
  await for (final requisicao in servidor) {
    // Identifica os segmentos da URL (ignorando barras sobrando)
    final partes =
        requisicao.uri.pathSegments.where((s) => s.isNotEmpty).toList();

    // ROTA DE CARROS
    if (partes.isNotEmpty && partes.first == 'carros') {
      await atender(requisicao);
    }

    // ROTA DE CLIENTES
    else if (partes.isNotEmpty && partes.first == 'cliente') {
      await atenderClientes(requisicao);
    }

    // ROTA DE ESTOQUE
    if (partes.isNotEmpty && partes.first == 'estoque') {
      await atender(requisicao);
    }

    // ROTA NAO ENCONTRADA
    else {
      await responder(
        requisicao.response,
        404,
        {'erro': 'Rota nao encontrada.'},
      );
    }
  }
}